package com.digitaldisconnections.fieldscribe;

import android.content.Context;
import android.content.ContextWrapper;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.graphics.Rect;
import android.net.Uri;
import android.util.TypedValue;
import android.view.View;
import android.view.ViewParent;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.TextView;
import android.widget.EditText;
import android.widget.SeekBar;
import androidx.test.core.app.ActivityScenario;
import android.os.Bundle;
import android.os.SystemClock;
import android.provider.OpenableColumns;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;

import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;

import static org.junit.Assert.*;

/** Private synthetic documents. No external picker, microphone or Internet. */
@RunWith(AndroidJUnit4.class)
public class RevisionRecoveryTest {
    private final Context app = InstrumentationRegistry.getInstrumentation().getTargetContext();
    private final String prefix = "Revision" + UUID.randomUUID();
    private final ArrayList<File> fixtures = new ArrayList<>();
    private final ArrayList<String> stores = new ArrayList<>();
    private Context sandbox;
    private Journal journal;
    private File root;

    @Before public void setUp() {
        // Keep recovery and receipt cleanup isolated from any real journal.
        root = new File(app.getCacheDir(), prefix);
        assertTrue(root.mkdir());
        sandbox = new ContextWrapper(app) {
            @Override public File getFilesDir() { return root; }
            @Override public File getCacheDir() { return root; }
            @Override public SharedPreferences getSharedPreferences(String name, int mode) {
                String store = prefix + name;
                if (!stores.contains(store)) stores.add(store);
                return app.getSharedPreferences(store, mode);
            }
        };
        journal = new Journal(sandbox);
    }

    @After public void tearDown() {
        for (File fixture : fixtures) fixture.delete();
        for (String store : stores) {
            // Wait out pending apply() writes before deleting this isolated
            // preference file. Otherwise a queued write can recreate it.
            assertTrue(app.getSharedPreferences(store, Context.MODE_PRIVATE).edit().clear().commit());
            app.deleteSharedPreferences(store);
        }
        File[] content = journal.folder.listFiles();
        if (content != null) for (File file : content) file.delete();
        journal.folder.delete();
        root.delete();
    }

    private File note(String title) throws IOException {
        File file = File.createTempFile("revision", ".wav", journal.folder);
        garden(file);
        journal.title(file, title);
        return file;
    }

    private void garden(File file) throws IOException {
        try (InputStream in = app.getAssets().open("Garden.wav")) {
            Wave.copy(in, file);
        }
    }

    private File input() throws IOException {
        File folder = new File(app.getFilesDir(), "recordings");
        File file = File.createTempFile(prefix, ".wav", folder);
        fixtures.add(file);
        garden(file);
        return file;
    }

    private Uri source(File file) {
        return androidx.core.content.FileProvider.getUriForFile(app, app.getPackageName() + ".audio", file);
    }

    private void run(VoiceJobs jobs, Runnable task) {
        InstrumentationRegistry.getInstrumentation().runOnMainSync(task);
        AtomicBoolean idle = new AtomicBoolean();
        for (int i = 0; i < 600; i++) {
            InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> idle.set(jobs.active == null));
            if (idle.get()) return;
            SystemClock.sleep(50);
        }
        fail("Offline job timed out");
    }

    private ImportBatch ready(boolean published) throws IOException {
        ImportBatch batch = ImportBatch.begin(sandbox, Collections.singletonList(source(input())));
        batch.describe(new VoiceJobs.Job());
        garden(batch.part(journal));
        assertTrue(journal.prepare(batch));
        batch.normalized = true;
        batch.persist();
        if (published) assertTrue(batch.part(journal).renameTo(batch.destination(journal)));
        return batch;
    }

    private static void replaceSamples(File file, long modified) throws IOException {
        long size = file.length();
        try (RandomAccessFile wav = new RandomAccessFile(file, "rw")) {
            wav.seek(44);
            for (int i = 0; i < 6000; i++) {
                short tone = (short) (17000 * Math.sin(i * 2 * Math.PI * 880 / 16000));
                wav.writeShort(Short.reverseBytes(tone));
            }
        }
        assertTrue(file.setLastModified(modified));
        assertEquals(modified, file.lastModified());
        assertEquals(size, file.length());
    }

    @Test public void identicalMetadataCannotAuthorizeDifferentAudioOrAWrongRepick() throws Exception {
        File original = input(), wrong = input(), right = input(), later = input();
        Uri pick = Exports.audioUri(app, original, "Identical");
        ImportBatch batch = ImportBatch.begin(sandbox, Arrays.asList(pick, source(later)));
        batch.describe(new VoiceJobs.Job());
        String digest = batch.current().digest;
        assertNotNull(digest);
        long stamp = original.lastModified();
        replaceSamples(original, stamp);
        replaceSamples(wrong, stamp);
        assertEquals(original.length(), wrong.length());
        VoiceJobs jobs = new VoiceJobs(sandbox);
        run(jobs, () -> jobs.resumeImport(null, false));
        assertTrue(jobs.pending.changed);
        assertTrue(jobs.pending.needsFile);
        assertEquals(0, jobs.pending.index);
        assertTrue(journal.search("").isEmpty());
        assertFalse(batch.part(journal).exists());
        assertEquals(digest, jobs.pending.current().digest);
        assertEquals(pick, jobs.pending.current().uri);
        Uri impostor = Exports.audioUri(app, wrong, "Identical");
        run(jobs, () -> jobs.resumeImport(impostor, false));
        assertEquals(0, jobs.pending.index);
        assertEquals(pick, jobs.pending.current().uri);
        assertEquals(digest, jobs.pending.current().digest);
        assertTrue(journal.search("").isEmpty());
        VoiceJobs reopened = new VoiceJobs(sandbox);
        assertTrue(reopened.pending.changed);
        run(reopened, () -> reopened.resumeImport(Exports.audioUri(app, right, "Identical"), false));
        assertNull(reopened.pending);
        assertEquals("Identical.wav", journal.title(batch.destination(journal)));
        assertTrue(journal.text(batch.destination(journal)).contains("garden"));
        assertEquals(2, journal.search("").size());
    }

    @Test public void laterMutationKeepsCommittedAudioAndCanBeSkipped() throws Exception {
        File first = input(), second = input();
        ImportBatch batch = ImportBatch.begin(sandbox, Arrays.asList(source(first), source(second)));
        batch.describe(new VoiceJobs.Job());
        replaceSamples(second, second.lastModified());
        VoiceJobs jobs = new VoiceJobs(sandbox);
        run(jobs, () -> jobs.resumeImport(null, false));
        assertNotNull(jobs.pending);
        assertEquals(1, jobs.pending.index);
        assertTrue(jobs.pending.changed);
        File published = batch.destination(journal);
        assertTrue(published.isFile());
        assertTrue(journal.text(published).contains("garden"));
        long stamp = published.lastModified();
        run(jobs, () -> jobs.resumeImport(null, true));
        assertNull(jobs.pending);
        assertTrue(jobs.summary.contains("Skipped 1 file."));
        assertFalse(jobs.summary.contains(app.getString(R.string.import_guide)));
        assertEquals(Collections.singletonList(published), journal.search(""));
        assertEquals(stamp, published.lastModified());
    }

    @Test public void interruptedFingerprintNeedsExplicitConfirmation() throws Exception {
        File input = input();
        ImportBatch.begin(sandbox, Collections.singletonList(source(input)));
        VoiceJobs jobs = new VoiceJobs(sandbox);
        assertTrue(jobs.pending.needsFile);
        assertNull(jobs.pending.current().digest);
        run(jobs, () -> jobs.resumeImport(null, false));
        assertTrue(journal.search("").isEmpty());
        assertTrue(jobs.pending.needsFile);
        run(jobs, () -> jobs.resumeImport(source(input), false));
        assertNull(jobs.pending);
        assertEquals(1, journal.search("").size());
    }

    @Test public void checkingIsBoundedCancelableAndReportsProgress() throws Exception {
        final int[] count = {0}, previous = {-1};
        InputStream generated = new InputStream() {
            @Override public int read() { throw new AssertionError(); }
            @Override public int read(byte[] bytes, int off, int length) {
                assertTrue(length <= 65536);
                if (++count[0] > 50) throw new AssertionError("Cancellation ignored");
                return length;
            }
        };
        assertThrows(java.util.concurrent.CancellationException.class, () -> AudioImport.copy(
            generated, 8 * 1024 * 1024, null, (stage, percent) -> {
                assertEquals("Checking file", stage);
                assertTrue(percent >= previous[0] && percent <= 100);
                previous[0] = percent;
                if (percent >= 10) throw new java.util.concurrent.CancellationException();
            }));
        assertEquals(13, count[0]);
        File obstruction = new File(root, "not-a-directory");
        assertTrue(obstruction.createNewFile());
        try {
            File path = new File(obstruction, "output.part");
            assertThrows(PcmSink.WriteFailure.class, () -> new PcmSink(path));
            assertThrows(PcmSink.WriteFailure.class, () -> AudioImport.copy(
                new java.io.ByteArrayInputStream(new byte[20]), 20, path, new VoiceJobs.Job()));
        } finally {
            assertTrue(obstruction.delete());
        }
    }

    @Test public void directoryWriteFailureKeepsBothInputsInOrder() throws Exception {
        File first = input(), second = input();
        ImportBatch batch = ImportBatch.begin(sandbox, Arrays.asList(source(first), source(second)));
        batch.describe(new VoiceJobs.Job());
        File displaced = new File(root, "temporarily-unavailable");
        assertTrue(journal.folder.renameTo(displaced));
        try {
            assertTrue(journal.folder.createNewFile()); // ENOTDIR, regardless of test UID.
            VoiceJobs jobs = new VoiceJobs(sandbox);
            run(jobs, () -> jobs.resumeImport(null, false));
            assertNotNull(jobs.pending);
            assertEquals(0, jobs.pending.index);
            assertEquals(0, ImportBatch.load(sandbox).index);
            assertEquals(0, jobs.pending.saved);
            assertFalse(jobs.pending.needsFile);
            assertTrue(jobs.error.contains("storage"));
        } finally {
            assertTrue(journal.folder.delete());
            assertTrue(displaced.renameTo(journal.folder));
        }
        VoiceJobs recovered = new VoiceJobs(sandbox);
        run(recovered, () -> recovered.resumeImport(null, false));
        assertNull(recovered.pending);
        assertEquals(2, journal.search("").size());
        assertEquals(first.getName(), journal.title(batch.destination(journal)));
        batch.index++;
        assertEquals(second.getName(), journal.title(batch.destination(journal)));
    }

    @Test public void completeWaveBeforeMetadataRecoversWithoutReopeningSource() throws Exception {
        File source = input();
        ImportBatch batch = ImportBatch.begin(sandbox, Collections.singletonList(source(source)));
        batch.describe(new VoiceJobs.Job());
        garden(batch.part(journal));
        assertTrue(source.delete());
        assertFalse(journal.queued(batch.destination(journal)));
        VoiceJobs jobs = new VoiceJobs(sandbox);
        assertTrue(jobs.pending.normalized);
        run(jobs, () -> jobs.resumeImport(null, false));
        assertNull(jobs.pending);
        assertTrue(journal.text(batch.destination(journal)).contains("garden"));
        assertEquals(1, journal.search("").size());
    }

    // Inject a failed commit in a single store, leaving the audio writable.
    private Context rejectingStore(String failingStore) {
        return rejectingStore(failingStore, false);
    }

    private Context rejectingStore(String failingStore, boolean publishBeforeFailure) {
        return rejectingStore(failingStore, publishBeforeFailure, false);
    }

    private Context rejectingStore(String failingStore, boolean publishBeforeFailure, boolean throwFailure) {
        return new ContextWrapper(sandbox) {
            @Override public SharedPreferences getSharedPreferences(String name, int mode) {
                SharedPreferences real = super.getSharedPreferences(name, mode);
                if (!failingStore.equals(name)) return real;
                ClassLoader loader = getClass().getClassLoader();
                return (SharedPreferences) Proxy.newProxyInstance(loader,
                    new Class<?>[]{SharedPreferences.class}, (prefs, method, args) -> {
                        if (!method.getName().equals("edit")) return method.invoke(real, args);
                        SharedPreferences.Editor editor = real.edit();
                        return Proxy.newProxyInstance(loader, new Class<?>[]{SharedPreferences.Editor.class},
                            (proxy, call, params) -> {
                                if (call.getName().equals("commit")) {
                                    if (publishBeforeFailure) editor.apply();
                                    if (throwFailure) throw new IllegalStateException("Simulated storage failure");
                                    return false;
                                }
                                Object value = call.invoke(editor, params);
                                return value == editor ? proxy : value;
                            });
                    });
            }
        };
    }

    @Test public void optionalSpeakerDataNeverObscuresOldWordsOrNotes() throws Exception {
        File file = note("Packing");
        journal.notes(file, "Private memo");
        SharedPreferences prefs = sandbox.getSharedPreferences("journal", Context.MODE_PRIVATE);
        String key = file.getName();
        String words = "First phrase\nA correction";
        String old = "[[0,2000,\"First phrase\",null],[2037,4000,\"Second\",\"A correction\"]]";
        assertTrue(prefs.edit().putString(key + "text", words).putString(key + "timeline", old).commit());
        Transcript original = journal.read(file);
        assertTrue(original.timed());
        assertTrue(original.speakerOptions().isEmpty());
        assertEquals(words, original.text());
        for (String invalid : Arrays.asList("null", "5", "{}", "\"   \"", "\"\\u202econtext\"")) {
            String damaged = old.replace("null]", "null," + invalid + "]");
            assertTrue(prefs.edit().putString(key + "timeline", damaged).commit());
            Transcript parsed = journal.read(file);
            assertTrue(parsed.timed());
            assertTrue(parsed.speakerOptions().isEmpty());
            assertEquals("A correction", parsed.cues.get(1).correction);
            assertEquals(words, parsed.text());
            assertEquals("Private memo", journal.notes(file));
        }
        journal.status(file, "Try again");
        assertTrue(journal.writeSpeakers(file, original.nameSpeaker(1, "غسان").nameSpeaker(0, "🧑🏾‍⚕️")));
        assertEquals("Try again", journal.status(file));
        Journal reopened = new Journal(sandbox);
        assertEquals(words, reopened.text(file));
        assertEquals(Arrays.asList("🧑🏾‍⚕️", "غسان"), new ArrayList<>(reopened.read(file).speakerOptions()));
        assertTrue(prefs.edit().putString(key + "text", "Earlier formatting\nA correction").commit());
        Transcript recovered = reopened.read(file);
        assertEquals("Earlier formatting", recovered.cues.get(0).correction);
        assertEquals("🧑🏾‍⚕️", recovered.cues.get(0).speaker);
        assertTrue(reopened.write(file, recovered.toggle().edit(1, "A new correction")));
        Transcript cleaned = journal.read(file);
        assertTrue(cleaned.clean);
        assertEquals("غسان", cleaned.cues.get(1).speaker);
        assertTrue(journal.write(file, cleaned.toggle().nameSpeaker(0, null).nameSpeaker(1, null)));
        assertTrue(reopened.read(file).speakerOptions().isEmpty());
        assertFalse(prefs.getString(key + "timeline", "").contains("غسان"));
        assertEquals("Earlier formatting\nA new correction", journal.text(file));
        assertEquals("Private memo", journal.notes(file));
    }

    @Test public void failedCommitsKeepPriorWordsLabelsAndRecoverableDraft() throws Exception {
        File file = note("Old take");
        Transcript named = new Transcript(Collections.singletonList(
            new Transcript.Cue(0, 4000, "original", "My correction")), true).nameSpeaker(0, "North Desk");
        assertTrue(journal.write(file, named));
        EditDraft draft = new EditDraft(file);
        draft.save(0, 2, "Work in progress", journal.title(file), named);
        for (int failure = 0; failure < 3; failure++) {
            Journal blocked = new Journal(rejectingStore("journal", failure > 0, failure == 2));
            assertFalse(blocked.writeSpeakers(file, named.nameSpeaker(0, "Wrong")));
            assertEquals("North Desk", journal.read(file).cues.get(0).speaker);
            assertFalse(blocked.write(file, named.nameSpeaker(0, "Wrong").edit(0, "New correction").toggle()));
            assertFalse(blocked.write(file, Transcript.untimed("Replacement")));
            journal.notes(file, "Later notes");
            Journal reopened = new Journal(sandbox);
            Transcript current = reopened.read(file);
            assertEquals("Old take", reopened.title(file));
            assertEquals("Later notes", reopened.notes(file));
            assertEquals("My correction", reopened.text(file));
            assertTrue(current.clean);
            assertEquals("North Desk", current.cues.get(0).speaker);
            assertEquals("Work in progress", draft.read(journal.title(file), current).text);
        }
        assertTrue(journal.write(file, named.edit(0, "Saved changes")));
        assertFalse(draft.exists());
        assertEquals("[North Desk] Saved changes", journal.read(file).text(true));
        assertTrue(journal.write(file, Transcript.untimed("Replacement")));
        assertTrue(journal.read(file).speakerOptions().isEmpty());
    }

    @Test public void onlySuccessfulRetranscriptionDropsNamesEvenWithIdenticalTimestamps() throws Exception {
        File file = note("Garden");
        VoiceJobs jobs = new VoiceJobs(sandbox);
        run(jobs, () -> jobs.retry(file));
        Transcript speech = journal.read(file);
        assertTrue(speech.timed());
        Transcript prior = speech.edit(0, "My correction").nameSpeaker(0, "Guest");
        assertTrue(journal.write(file, prior));
        journal.notes(file, "Separate note");
        run(jobs, () -> { jobs.retry(file); jobs.cancel(jobs.active); });
        assertTrue(journal.status(file).contains("canceled"));
        assertEquals(prior.text(true), journal.read(file).text(true));

        try (RandomAccessFile audio = new RandomAccessFile(file, "rw")) {
            audio.setLength(11);
        }
        run(jobs, () -> jobs.retry(file));
        assertFalse(journal.status(file).isEmpty());
        assertEquals(prior.text(true), journal.read(file).text(true));
        try (RandomAccessFile audio = new RandomAccessFile(file, "rw")) {
            audio.write(Wave.header(32000));
            audio.write(new byte[32000]);
        }
        run(jobs, () -> jobs.retry(file));
        assertEquals(VoiceJobs.NO_SPEECH, journal.status(file));
        assertEquals(prior.text(true), journal.read(file).text(true));

        garden(file);
        VoiceJobs full = new VoiceJobs(rejectingStore("journal", true));
        run(full, () -> full.retry(file));
        assertEquals(app.getString(R.string.transcript_save_failed), journal.status(file));
        assertEquals(prior.text(true), journal.read(file).text(true));
        run(jobs, () -> jobs.retry(file));
        Transcript fresh = journal.read(file);
        assertTrue(journal.status(file).isEmpty());
        assertTrue(fresh.speakerOptions().isEmpty());
        assertEquals(speech.text(), fresh.text());
        assertEquals(prior.cues.get(0).start, fresh.cues.get(0).start);
        assertEquals("Separate note", journal.notes(file));
    }

    @Test public void combinedSelectionNeverIncludesNamesOrNotes() throws Exception {
        File a = note("Panel"), b = note("Summary");
        Transcript named = new Transcript(Collections.singletonList(
            new Transcript.Cue(0, 2500, "Words", null)), false).nameSpeaker(0, "Facilitator");
        assertTrue(journal.write(a, named));
        assertTrue(journal.write(b, Transcript.untimed("Other words")));
        journal.notes(a, "Private");
        assertTrue(journal.read(b).speakerOptions().isEmpty());
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        Exports.combined(journal, new File[]{a, b}, output);
        assertEquals("Panel\n\nWords\n\nSummary\n\nOther words", output.toString("UTF-8"));
        assertTrue(journal.delete(a));
        assertTrue(journal.read(a).speakerOptions().isEmpty());
    }

    @Test public void unreadableAudioShowsTheSameLimitsAsFirstLaunch() throws Exception {
        File bad = input();
        try (RandomAccessFile out = new RandomAccessFile(bad, "rw")) { out.setLength(50); }
        VoiceJobs jobs = new VoiceJobs(sandbox);
        run(jobs, () -> jobs.importFiles(Collections.singletonList(source(bad))));
        assertNull(jobs.pending);
        assertTrue(journal.search("").isEmpty());
        assertEquals(50, bad.length());
        assertTrue(jobs.summary.contains(bad.getName()));
        String guide = app.getString(R.string.import_guide);
        for (String key : new String[]{"M4A", "AAC", "MP3", "WAV", "PCM", "2 hours", "512 MB"})
            assertTrue(guide.contains(key));
        assertTrue(jobs.summary.contains(guide));
        assertTrue(app.getString(R.string.first_import, guide).contains(guide));
    }

    @Test public void failedJournalCommitKeepsSyncedWavUntilStorageReturns() throws Exception {
        File selected = input();
        ImportBatch batch = ImportBatch.begin(sandbox, Collections.singletonList(source(selected)));
        batch.describe(new VoiceJobs.Job());
        VoiceJobs blocked = new VoiceJobs(rejectingStore("journal"));
        run(blocked, () -> blocked.resumeImport(null, false));
        assertNotNull(blocked.pending);
        assertTrue(blocked.pending.normalized);
        assertEquals(0, blocked.pending.index);
        assertTrue(batch.readyPart(journal));
        assertFalse(batch.destination(journal).exists());
        assertTrue(selected.delete());
        VoiceJobs recovered = new VoiceJobs(sandbox);
        run(recovered, () -> recovered.resumeImport(null, false));
        assertNull(recovered.pending);
        assertFalse(batch.part(journal).exists());
        assertTrue(journal.text(batch.destination(journal)).contains("garden"));
    }

    @Test public void deletedEntryNeverReturnsFromStaleReceiptEvenWhenReconciliationCannotCommit() throws Exception {
        for (boolean reject : new boolean[]{false, true}) {
            File first = input(), second = input();
            ImportBatch batch = ImportBatch.begin(sandbox, Arrays.asList(source(first), source(second)));
            batch.describe(new VoiceJobs.Job());
            SharedPreferences receipts = sandbox.getSharedPreferences("pending_documents", Context.MODE_PRIVATE);
            String stale = receipts.getString("batch", null);
            File file = batch.destination(journal);
            garden(file);
            assertTrue(journal.prepare(batch));
            assertTrue(journal.settle(file, Transcript.untimed("Already transcribed"), null));
            VoiceJobs recovered = new VoiceJobs(reject ? rejectingStore("pending_documents") : sandbox);
            assertEquals(reject ? 0 : 1, recovered.pending.index);
            assertEquals(reject ? 0 : 1, ImportBatch.load(sandbox).index);
            // SharedPreferences may have applied a failed update in memory.
            // Deletion still sees the journal's independent transaction ID.
            if (reject) assertTrue(receipts.edit().remove("batch").commit());
            assertTrue(recovered.journal.delete(file));
            assertTrue(journal.removed(file));
            assertFalse(file.exists());
            assertTrue(receipts.edit().putString("batch", stale).commit());
            VoiceJobs after = new VoiceJobs(sandbox);
            assertEquals(1, after.pending.index);
            run(after, () -> after.resumeImport(null, false));
            assertNull(after.pending);
            assertFalse(file.exists());
            assertFalse(journal.removed(file));
            assertTrue(after.summary.contains("1 of 2 recordings saved"));
            batch.index++;
            assertTrue(batch.destination(journal).exists());
            assertEquals(second.getName(), journal.title(batch.destination(journal)));
            assertTrue(journal.delete(batch.destination(journal)));
            assertTrue(journal.search("").isEmpty());
        }
    }

    @Test public void syncedPartialWavFinishesExactlyOnceWithoutProvider() throws Exception {
        ImportBatch batch = ready(false);
        assertTrue(fixtures.get(0).delete());
        VoiceJobs jobs = new VoiceJobs(sandbox);
        assertNotNull(jobs.pending);
        assertTrue(batch.part(journal).isFile());
        assertNull(jobs.active);
        run(jobs, () -> jobs.resumeImport(null, false));
        assertNull(ImportBatch.load(sandbox));
        assertEquals(Collections.singletonList(batch.destination(journal)), journal.search(""));
        assertTrue(journal.text(jobs.completed).toLowerCase().contains("garden"));
        assertFalse(journal.queued(jobs.completed));
        assertFalse(batch.part(journal).exists());
        assertNull(new VoiceJobs(sandbox).pending);
    }

    @Test public void preparationBeforeReceiptAndStopBeforeRenameKeepTheAudio() throws Exception {
        for (boolean stopped : new boolean[]{false, true}) {
            ImportBatch batch = ready(false);
            batch.normalized = false;
            batch.persist(); // Journal preparation survived but the receipt is one write behind.
            if (stopped) batch.stop();
            File wav = batch.destination(journal);
            VoiceJobs jobs = new VoiceJobs(sandbox);
            if (stopped) {
                assertNull(jobs.pending);
                assertTrue(journal.status(wav).contains("canceled"));
                assertTrue(journal.text(wav).isEmpty());
            } else {
                assertTrue(jobs.pending.normalized);
                assertTrue(fixtures.get(0).delete());
                run(jobs, () -> jobs.resumeImport(null, false));
                assertTrue(journal.text(wav).contains("garden"));
            }
            assertTrue(wav.isFile());
            assertFalse(journal.queued(wav));
            assertNull(ImportBatch.load(sandbox));
        }
    }

    @Test public void malformedReceiptCannotBlockNextImportOrDeleteUnrelatedFiles() throws Exception {
        ImportBatch prepared = ready(false);
        File awaiting = prepared.destination(journal);
        File original = note("Original voice");
        journal.write(original, Transcript.untimed("Previously saved"));
        File unrelated = new File(journal.folder, "import-not-a-recording.part");
        assertTrue(unrelated.createNewFile());
        sandbox.getSharedPreferences("pending_documents", Context.MODE_PRIVATE)
            .edit().putString("batch", "{").commit();
        VoiceJobs jobs = new VoiceJobs(sandbox);
        assertNotNull(jobs.error);
        assertNull(jobs.pending);
        assertTrue(unrelated.isFile());
        assertTrue(awaiting.isFile());
        assertFalse(journal.queued(awaiting));
        assertTrue(journal.status(awaiting).contains("interrupted"));
        assertTrue(original.isFile());
        assertEquals("Previously saved", journal.text(original));
        ImportBatch next = ImportBatch.begin(sandbox, Collections.singletonList(source(input())));
        assertNotNull(next);
        next.clear();
    }

    @Test public void settledEditsAndDraftsWinOverLateResumeAndDeletionStaysDeleted() throws Exception {
        for (int mode = 0; mode < 4; mode++) {
            ImportBatch batch = ready(true);
            File file = batch.destination(journal);
            if (mode == 0) journal.write(file, Transcript.untimed("Personal correction"));
            if (mode == 1) assertTrue(journal.delete(file));
            if (mode == 2) new EditDraft(file).save(0, 5, "Draft", journal.title(file), journal.read(file));
            if (mode == 3) assertTrue(journal.settle(file, Transcript.untimed("Already settled"), null));
            VoiceJobs jobs = new VoiceJobs(sandbox);
            run(jobs, () -> jobs.resumeImport(null, false));
            assertNull(ImportBatch.load(sandbox));
            if (mode == 0) assertEquals("Personal correction", journal.text(file));
            if (mode == 1) assertFalse(file.exists());
            if (mode == 2) {
                assertEquals("Draft", new EditDraft(file).read(journal.title(file), journal.read(file)).text);
                assertEquals("", journal.text(file));
            }
            if (mode == 3) assertEquals("Already settled", journal.text(file));
            assertFalse(journal.queued(file));
        }
    }

    @Test public void missingDocumentRejectsWrongNameAndRestoresOrder() throws Exception {
        File first = input(), second = input();
        ImportBatch batch = ImportBatch.begin(sandbox, Arrays.asList(source(first), source(second)));
        batch.describe(new VoiceJobs.Job());
        assertTrue(first.delete());
        VoiceJobs jobs = new VoiceJobs(sandbox);
        run(jobs, () -> jobs.resumeImport(null, false));
        assertTrue(jobs.pending.needsFile);
        assertEquals(0, jobs.pending.index);
        assertTrue(journal.search("").isEmpty());
        run(jobs, () -> jobs.resumeImport(source(second), false));
        assertTrue(jobs.pending.needsFile);
        assertTrue(journal.search("").isEmpty());
        garden(first);
        VoiceJobs restarted = new VoiceJobs(sandbox);
        assertTrue(restarted.pending.needsFile);
        run(restarted, () -> restarted.resumeImport(source(first), false));
        assertNull(restarted.pending);
        assertEquals(2, journal.search("").size());
        assertEquals(first.getName(), journal.title(batch.destination(journal)));
        batch.index++;
        assertEquals(second.getName(), journal.title(batch.destination(journal)));
        assertNull(ImportBatch.load(sandbox));
    }

    @Test public void intentionalStopAndInterruptedRetryNeverStartWorkOnTheirOwn() throws Exception {
        ImportBatch batch = ready(true);
        File file = batch.destination(journal);
        batch.stop();
        batch.persist(); // Race a late cursor save against the explicit Stop.
        VoiceJobs startup = new VoiceJobs(sandbox);
        assertNull(startup.active);
        assertNull(startup.pending);
        assertFalse(journal.queued(file));
        assertTrue(file.exists());
        assertTrue(journal.status(file).contains("canceled"));
        journal.write(file, Transcript.untimed("Private correction"));
        journal.recognizing(file);
        VoiceJobs interrupted = new VoiceJobs(sandbox);
        assertNull(interrupted.active);
        assertNull(interrupted.pending);
        assertTrue(journal.status(file).contains("interrupted"));
        assertEquals("Private correction", journal.text(file));
    }

    @Test public void unavailableItemCanBeSkippedAndIntentionalStopCannotReturn() throws Exception {
        File first = input(), second = input();
        ImportBatch batch = ImportBatch.begin(sandbox, Arrays.asList(source(first), source(second)));
        batch.describe(new VoiceJobs.Job());
        assertTrue(first.delete());
        VoiceJobs jobs = new VoiceJobs(sandbox);
        run(jobs, () -> jobs.resumeImport(null, false));
        assertTrue(jobs.pending.needsFile);
        run(jobs, () -> jobs.resumeImport(null, true));
        assertNull(jobs.pending);
        assertEquals(1, journal.search("").size());
        assertEquals(second.getName(), journal.title(journal.search("").get(0)));
        ImportBatch.begin(sandbox, Collections.singletonList(source(second)));
        VoiceJobs paused = new VoiceJobs(sandbox);
        run(paused, paused::stopImport);
        assertNull(ImportBatch.load(sandbox));
        assertNull(new VoiceJobs(sandbox).pending);
        assertEquals(1, journal.search("").size());
    }

    @Test public void atomicDraftAtMaximumUtf8SizeBelongsToItsExactOriginal() throws Exception {
        File file = note("Original");
        Transcript original = Transcript.untimed("Current");
        journal.write(file, original);
        EditDraft draft = new EditDraft(file);
        for (int length : new int[]{65535, 65536, 65537, 68000, 500000}) {
            String text = "界".repeat(length);
            draft.save(0, length - 1, text, "Original", original);
            EditDraft.Value saved = draft.read("Original", original);
            assertEquals(length - 1, saved.cursor);
            assertEquals(text, saved.text);
            assertNull(draft.read("Original", Transcript.untimed("Edited elsewhere")));
        }
        File other = note("Original");
        File first = new File(journal.folder, file.getName() + ".draft");
        File wrong = new File(journal.folder, other.getName() + ".draft");
        assertTrue(first.renameTo(wrong));
        assertNull(new EditDraft(other).read("Original", original));
        draft.save(-1, 3, "New title", "Original", original);
        assertNull(draft.read("Renamed", original));
        journal.write(file, Transcript.untimed("Accepted"));
        assertFalse(draft.exists());
        assertTrue(journal.delete(other));
        assertFalse(wrong.exists());
    }

    private static TextView label(View root, String words) {
        ArrayList<View> found = new ArrayList<>();
        root.findViewsWithText(found, words, View.FIND_VIEWS_WITH_TEXT);
        assertEquals(words, 1, found.size());
        return (TextView) found.get(0);
    }

    @Test public void notebookRefitsButtonsAndToolsWithoutShrinkingTouchTargets() throws Exception {
        note("Project");
        note("Friday");
        try (ActivityScenario<MainActivity> screen = ActivityScenario.launch(MainActivity.class)) {
            screen.onActivity(a -> {
                Journal real = a.journal;
                View header;
                try {
                    a.journal = journal;
                    ListView list = new NotebookView(a).build();
                    header = list.getAdapter().getView(0, null, list);
                } finally {
                    a.journal = real;
                }
                TextView record = label(header, "Record"), add = label(header, "Import");
                TextView title = label(header, "Notebook"), count = label(header, "2 notes");
                // A 360 dp viewport with two 14 dp notebook gutters. Change only
                // text metrics to exercise both directions without a config reset.
                int width = a.ui.dp(332);
                for (int scale : new int[]{1, 2, 1}) {
                    record.setTextSize(TypedValue.COMPLEX_UNIT_PX, a.ui.dp(18 * scale));
                    add.setTextSize(TypedValue.COMPLEX_UNIT_PX, a.ui.dp(18 * scale));
                    title.setTextSize(TypedValue.COMPLEX_UNIT_PX, a.ui.dp(27 * scale));
                    count.setTextSize(TypedValue.COMPLEX_UNIT_PX, a.ui.dp(14 * scale));
                    header.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY), 0);
                    header.layout(0, 0, width, header.getMeasuredHeight());
                    for (TextView button : new TextView[]{record, add}) {
                        assertNotNull(button.getCompoundDrawablesRelative()[0]);
                        assertEquals(1, button.getLineCount());
                        assertTrue(button.getHeight() >= a.ui.dp(62));
                    }
                    assertEquals(scale == 1, record.getTop() == add.getTop());
                    assertEquals(scale == 1, ((LinearLayout) title.getParent()).getOrientation() == LinearLayout.HORIZONTAL);
                    if (scale == 2) assertTrue(record.getBottom() < add.getTop());
                }
            });
        }
    }

    private static View visiblePhrase(View root, String words) {
        View phrase = label(root, words);
        Rect visible = new Rect();
        assertTrue(words, phrase.getLocalVisibleRect(visible));
        assertEquals(words, phrase.getHeight(), visible.height());
        return phrase;
    }

    @Test public void searchPositionsTimedPhrasesAndRevealsTheFinalPrivateLine() throws Exception {
        File file = input();
        Journal live = new Journal(app);
        live.write(file, new Transcript(Arrays.asList(
            new Transcript.Cue(80, 760, "First alpha", null),
            new Transcript.Cue(1320, 3560, "beta gamma Friday", null),
            new Transcript.Cue(3800, 5440, "After that", null)), false));
        // Keep the generated title from matching either transcript query.
        live.title(file, "Greenhouse schedule and deliveries");
        StringBuilder notes = new StringBuilder();
        for (int i = 0; i < 75; i++) notes.append("A separate paragraph on the gardening schedule.\n");
        int offset = notes.length();
        String target = "Lantern 14265";
        live.notes(file, notes.append(target).toString());
        try (ActivityScenario<MainActivity> screen = ActivityScenario.launch(MainActivity.class)) {
            for (String query : new String[]{"alpha beta", "beta gamma", target}) {
                assertTrue(live.search(query).contains(file));
                screen.onActivity(a -> {
                    a.query = query;
                    a.open(file);
                });
                InstrumentationRegistry.getInstrumentation().waitForIdleSync();
                SystemClock.sleep(250);
                screen.onActivity(a -> {
                    View root = a.getWindow().getDecorView();
                    ArrayList<View> views = new ArrayList<>();
                    if (!target.equals(query)) {
                        if (query.startsWith("alpha")) visiblePhrase(root, "First alpha");
                        View phrase = visiblePhrase(root, "beta gamma Friday");
                        // A short viewport may detach the fixed header when the cue
                        // scrolls into view. Check the same live slider in either case.
                        ViewParent parent = phrase.getParent();
                        while (parent != null && !(parent instanceof ListView)) parent = parent.getParent();
                        assertNotNull(parent);
                        ListView list = (ListView) parent;
                        assertEquals(1, list.getHeaderViewsCount());
                        View header = list.getAdapter().getView(0, null, list);
                        header.findViewsWithText(views, "Playback position", View.FIND_VIEWS_WITH_CONTENT_DESCRIPTION);
                        assertEquals(1, views.size());
                        assertEquals(query.startsWith("alpha") ? 80 : 1320, ((SeekBar) views.get(0)).getProgress());
                    } else {
                        root.findViewsWithText(views, target, View.FIND_VIEWS_WITH_TEXT);
                        assertEquals(1, views.size());
                        EditText field = (EditText) views.get(0);
                        assertFalse(field.hasFocus());
                        Rect bounds = new Rect();
                        assertTrue(field.getLocalVisibleRect(bounds));
                        int line = field.getLayout().getLineForOffset(offset);
                        int top = field.getTotalPaddingTop() + field.getLayout().getLineTop(line);
                        int bottom = field.getTotalPaddingTop() + field.getLayout().getLineBottom(line);
                        assertTrue(top >= bounds.top && bottom <= bounds.bottom);
                    }
                });
            }
            assertFalse(live.text(file).contains(target));
        } finally {
            assertTrue(live.delete(file));
        }
    }

    @Test public void exportIsOrderedAndNeverCombinesNotesOrAudio() throws Exception {
        File a = note("Plan"), b = note("Meeting"), c = note("Silent");
        journal.write(a, Transcript.untimed("First"));
        journal.write(b, Transcript.untimed("Second λ"));
        journal.notes(a, "CONFIDENTIAL");
        TranscriptSelection selection = new TranscriptSelection(sandbox);
        assertTrue(selection.toggle(b, journal));
        assertFalse(selection.toggle(c, journal));
        assertTrue(selection.toggle(a, journal));
        Bundle state = new Bundle();
        selection.save(state);
        TranscriptSelection restored = TranscriptSelection.restore(sandbox, state, journal);
        assertEquals(2, restored.size());
        assertEquals(1, restored.order(b));
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        Exports.combined(journal, restored.files(), bytes);
        assertEquals("Meeting\n\nSecond λ\n\nPlan\n\nFirst", new String(bytes.toByteArray(), StandardCharsets.UTF_8));
        restored.discard();
        assertNull(TranscriptSelection.restore(sandbox, state, journal));
    }

    @Test public void audioShareNamesTheRecordingAndPreservesEveryByte() throws Exception {
        File file = input();
        Uri shared = Exports.audioUri(app, file, "Garden: phase 2.MP3");
        try (Cursor cursor = app.getContentResolver().query(shared, null, null, null, null)) {
            assertTrue(cursor.moveToFirst());
            assertEquals("Garden_ phase 2.wav", cursor.getString(cursor.getColumnIndexOrThrow(OpenableColumns.DISPLAY_NAME)));
            assertEquals(file.length(), cursor.getLong(cursor.getColumnIndexOrThrow(OpenableColumns.SIZE)));
        }
        byte[] expected = new byte[(int) file.length()];
        byte[] actual = new byte[expected.length];
        try (DataInputStream in = new DataInputStream(new FileInputStream(file))) { in.readFully(expected); }
        try (DataInputStream in = new DataInputStream(app.getContentResolver().openInputStream(shared))) {
            in.readFully(actual);
            assertEquals(-1, in.read());
        }
        assertArrayEquals(expected, actual);
    }
}
