package com.digitaldisconnections.fieldscribe;

import android.content.Context;
import android.graphics.Bitmap;
import android.media.AudioManager;
import android.os.SystemClock;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.TextView;

import androidx.lifecycle.Lifecycle;
import androidx.test.core.app.ActivityScenario;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.Test;
import org.junit.runner.RunWith;

import java.io.DataInputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.util.Arrays;
import java.util.concurrent.atomic.AtomicReference;

import static org.junit.Assert.*;

/** Synthetic source only. These tests never request microphone access. */
@RunWith(AndroidJUnit4.class)
public class SyntheticCaptureTest {
    private final Context app = InstrumentationRegistry.getInstrumentation().getTargetContext();
    private final VoiceJobs jobs = ((BeeboApp) app.getApplicationContext()).jobs;
    private VoiceJobs.Job owned;

    private static class Fixture implements Capture.Input {
        final byte[] samples;
        int position;
        long started;
        volatile boolean released;

        Fixture(Context app) throws IOException {
            try (DataInputStream in = new DataInputStream(app.getAssets().open("Garden.wav"))) {
                samples = new byte[Wave.locate(in)];
                in.readFully(samples);
            }
        }

        @Override public int read(byte[] block, int offset, int size) {
            assertFalse(released);
            if (started == 0) started = SystemClock.elapsedRealtime();
            int available = (int) ((SystemClock.elapsedRealtime() - started) * 32L) - position;
            int index = position % samples.length;
            int count = Math.min(available, Math.min(size, samples.length - index));
            System.arraycopy(samples, index, block, offset, count);
            position += count;
            return count;
        }

        @Override public void release() { released = true; }
    }

    private static Button button(View root, String title) {
        if (root instanceof Button && title.contentEquals(((Button) root).getText())) return (Button) root;
        if (root instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) root;
            for (int i = 0; i < group.getChildCount(); i++) {
                Button found = button(group.getChildAt(i), title);
                if (found != null) return found;
            }
        }
        return null;
    }

    private static boolean contains(View root, String needle) {
        if (root instanceof TextView && ((TextView) root).getText().toString().contains(needle)) return true;
        if (root instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) root;
            for (int i = 0; i < group.getChildCount(); i++)
                if (contains(group.getChildAt(i), needle)) return true;
        }
        return false;
    }

    private void snapshot(String name) throws IOException {
        if (!"true".equals(InstrumentationRegistry.getArguments().getString("screens"))) return;
        SystemClock.sleep(350); // Wait for the window transition before asking SurfaceFlinger.
        Bitmap image = InstrumentationRegistry.getInstrumentation().getUiAutomation().takeScreenshot();
        try (FileOutputStream out = new FileOutputStream(new File(app.getCacheDir(), name + ".png"))) {
            assertTrue(image.compress(Bitmap.CompressFormat.PNG, 100, out));
        } finally {
            image.recycle();
        }
    }

    private void click(ActivityScenario<MainActivity> scenario, String label) {
        scenario.onActivity(host -> {
            Button target = button(host.getWindow().getDecorView(), label);
            assertNotNull(label + " missing", target);
            assertTrue(target.isEnabled());
            target.performClick();
        });
    }

    private Capture begin(ActivityScenario<MainActivity> scenario, Fixture input) {
        Capture capture = new Capture();
        capture.attach(input);
        scenario.onActivity(host -> {
            assertNull(jobs.active);
            jobs.record(capture);
            owned = jobs.active;
            host.showJob();
        });
        return capture;
    }

    private File awaitSaved() {
        AtomicReference<File> result = new AtomicReference<>();
        for (int i = 0; i < 600; i++) {
            InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
                if (jobs.active == null) result.set(owned.file);
            });
            if (result.get() != null) return result.get();
            SystemClock.sleep(100);
        }
        throw new AssertionError("Transcription timed out");
    }

    @Test public void captureMarkerPauseResumeFinishAndReopen() throws Exception {
        try (ActivityScenario<MainActivity> scenario = ActivityScenario.launch(MainActivity.class)) {
            Fixture first = new Fixture(app);
            Capture capture = begin(scenario, first);
            SystemClock.sleep(4300);
            snapshot("synthetic-recording");
            click(scenario, "Mark");
            click(scenario, "Pause");
            assertTrue(capture.paused());
            assertTrue(first.released);
            int elapsed = capture.take.elapsedMs();
            SystemClock.sleep(2400);
            snapshot("synthetic-paused");
            assertEquals(elapsed, capture.take.elapsedMs());
            Fixture next = new Fixture(app);
            capture.attach(next);
            capture.silenced(first);
            SystemClock.sleep(2000);
            assertTrue(capture.take.elapsedMs() > elapsed + 1200);
            click(scenario, "Finish");
            assertTrue(next.released);
            File file = awaitSaved();
            assertEquals(1, jobs.journal.markers(file).size());
            assertEquals("", Recording.notice(file));
            assertTrue(jobs.journal.read(file).timed());
            assertTrue(jobs.journal.text(file).contains("garden"));
            scenario.recreate();
            assertFalse(capture.take.active());
            assertTrue(jobs.journal.delete(file));
        }
    }

    @Test public void exactZeroHintClearsOnSoundAndPause() {
        try (ActivityScenario<MainActivity> scenario = ActivityScenario.launch(MainActivity.class)) {
            scenario.onActivity(host -> {
                Capture capture = new Capture();
                class Signal implements Capture.Input {
                    byte level;
                    public int read(byte[] pcm, int offset, int count) {
                        Arrays.fill(pcm, offset, offset + count, (byte) 0);
                        pcm[offset] = level;
                        return count;
                    }
                    public void release() {}
                }
                Signal input = new Signal();
                capture.attach(input);
                VoiceJobs.Job active = new VoiceJobs.Job();
                active.capture = capture;
                RecorderView screen = new RecorderView(host, active);
                View root = screen.build();
                String hint = "No sound yet. Check the mic.";
                byte[] buffer = new byte[128000];
                for (int i = 0; i < 2; i++) {
                    input.level = 0;
                    capture.read(buffer, 0, 127998);
                    screen.refresh();
                    assertFalse(contains(root, hint));
                    capture.read(buffer, 0, 2);
                    screen.refresh();
                    assertTrue(contains(root, hint));
                    assertTrue(button(root, "Finish").isEnabled());
                    assertTrue(button(root, "Pause").isEnabled());
                    if (i == 0) {
                        input.level = 1;
                        capture.read(buffer, 0, 2);
                    } else capture.pause();
                    screen.refresh();
                    assertFalse(contains(root, hint));
                    assertTrue(capture.take.active());
                }
                assertTrue(button(root, "Resume").isEnabled());
                screen.close();
            });
        }
    }

    @Test public void blockedResumeKeepsTheNotePausedAndTheReasonVisible() {
        try (ActivityScenario<MainActivity> scenario = ActivityScenario.launch(MainActivity.class)) {
            scenario.onActivity(host -> {
                VoiceJobs.Job paused = new VoiceJobs.Job();
                paused.capture = new Capture();
                RecorderView screen = new RecorderView(host, paused);
                View root = screen.build();
                screen.refresh();
                assertTrue(paused.capture.paused());
                for (int mode : new int[]{AudioManager.MODE_IN_COMMUNICATION, AudioManager.MODE_NORMAL}) {
                    Microphone.Blocked blocked = assertThrows(Microphone.Blocked.class,
                        () -> Microphone.requireAvailable(mode, mode == AudioManager.MODE_NORMAL, false));
                    screen.resumeFailure(blocked);
                    screen.refresh();
                    assertTrue(contains(root, blocked.resume));
                    assertTrue(button(root, "Resume").isEnabled());
                    assertTrue(button(root, "Finish").isEnabled());
                    assertTrue(paused.capture.paused());
                }
                screen.resumeFailure(new IllegalStateException());
                assertTrue(contains(root, "Microphone unavailable"));
                assertFalse(contains(root, "Unmute"));
                screen.close();
            });
        }
    }

    @Test public void modeChangeWithOngoingSpeechSavesOnlyTheVerifiedPrefix() throws Exception {
        // This provider never sends a silencing callback, even on hangup.
        Fixture stream = new Fixture(app) {
            @Override public Recording.End interruption() {
                int mode = position >= 64000 ? AudioManager.MODE_IN_CALL : AudioManager.MODE_RINGTONE;
                return Microphone.interruption(mode, false);
            }
        };
        try (ActivityScenario<MainActivity> scenario = ActivityScenario.launch(MainActivity.class)) {
            Capture capture = begin(scenario, stream);
            File saved = awaitSaved();
            try {
                assertTrue(stream.released);
                assertFalse(capture.take.active());
                assertTrue(Recording.notice(saved).contains("call audio"));
                assertTrue(Recording.notice(saved).contains("Tap Record"));
                byte[] bytes = java.nio.file.Files.readAllBytes(saved.toPath());
                int length = bytes.length - 44;
                assertTrue(length >= 64000 - 4096 && length < 64000);
                assertArrayEquals(Arrays.copyOf(stream.samples, length), Arrays.copyOfRange(bytes, 44, bytes.length));
                scenario.recreate();
                InstrumentationRegistry.getInstrumentation().waitForIdleSync();
                scenario.onActivity(host -> {
                    assertNull(jobs.active);
                    assertTrue(contains(host.getWindow().getDecorView(), "call audio"));
                });
                snapshot("call-mode-stop");
            } finally {
                assertTrue(jobs.journal.delete(saved));
            }
        }
    }

    @Test public void backgroundStopsAndDoesNotRestart() throws Exception {
        try (ActivityScenario<MainActivity> scenario = ActivityScenario.launch(MainActivity.class)) {
            Fixture first = new Fixture(app);
            Capture capture = begin(scenario, first);
            SystemClock.sleep(1500);
            scenario.moveToState(Lifecycle.State.CREATED);
            assertFalse(capture.take.active());
            assertTrue(first.released);
            scenario.moveToState(Lifecycle.State.RESUMED);
            File file = awaitSaved();
            assertTrue(Recording.notice(file).contains("left the app"));
            scenario.onActivity(host -> assertNull(jobs.active));
            assertTrue(jobs.journal.delete(file));
        }
    }

    @Test public void longNoteSearchRestoresNearTheLastCueAndKeepsPrivateNotesSeparate() throws Exception {
        File file = File.createTempFile("test-", ".wav", jobs.journal.folder);
        try {
            try (RandomAccessFile audio = new RandomAccessFile(file, "rw")) {
                audio.write(Wave.header(Wave.MAX));
                audio.setLength(Wave.MAX + 44L);
            }
            Transcript.Builder builder = new Transcript.Builder(7200000);
            for (int i = 0; i < 2880; i++) {
                int start = i * 2500;
                builder.word(i == 2700 ? "the final planting plan" : "bring the gardening tools",
                    start, start + 1600);
            }
            Journal book = jobs.journal;
            book.title(file, "Garden planning");
            book.notes(file, "My private reminder");
            book.write(file, builder.build());
            book.pin(file);
            book.markers(file, Arrays.asList(1000, 6750000));
            assertTrue(book.search("PRIVATE REMINDER").contains(file));
            assertTrue(book.pinned(file));
            assertEquals(2700, book.read(file).firstMatch("Final planting"));
            assertFalse(book.text(file).contains("private"));
            try (ActivityScenario<MainActivity> scenario = ActivityScenario.launch(MainActivity.class)) {
                scenario.onActivity(host -> {
                    host.query = "final planting";
                    host.open(file);
                });
                InstrumentationRegistry.getInstrumentation().waitForIdleSync();
                snapshot("long-note-match");
                scenario.onActivity(host -> assertTrue(contains(host.getWindow().getDecorView(), "the final planting plan")));
                scenario.recreate();
                InstrumentationRegistry.getInstrumentation().waitForIdleSync();
                scenario.onActivity(host -> assertTrue(contains(host.getWindow().getDecorView(), "the final planting plan")));
            }
            assertEquals(Arrays.asList(1000, 6750000), new Journal(app).markers(file));
        } finally {
            assertTrue(jobs.journal.delete(file));
            assertFalse(jobs.journal.pinned(file));
            assertEquals("", jobs.journal.notes(file));
        }
    }
}
