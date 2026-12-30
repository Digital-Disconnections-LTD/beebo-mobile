package com.digitaldisconnections.fieldscribe;

import android.content.Context;
import android.os.CancellationSignal;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;
import org.junit.runner.RunWith;
import java.io.*;
import java.util.concurrent.CancellationException;
import static org.junit.Assert.*;

@RunWith(AndroidJUnit4.class)
public class OfflineAudioTest {
    private final Context app = InstrumentationRegistry.getInstrumentation().getTargetContext();
    @Rule public TemporaryFolder folder = new TemporaryFolder(app.getCacheDir());
    private final Progress progress = (stage, percent) -> assertTrue(percent >= -1 && percent <= 100);

    private File fixture(String name) throws IOException {
        File src = folder.newFile(name);
        try (InputStream in = InstrumentationRegistry.getInstrumentation().getContext().getAssets().open(name)) {
            AudioImport.copy(in, -1, src, progress);
        }
        return src;
    }

    private Transcript recognize(File wav) throws Exception {
        int ms;
        try (DataInputStream in = new DataInputStream(new FileInputStream(wav))) {
            int data = Wave.locate(in);
            ms = data / 32;
            assertEquals(wav.length(), data + 44L);
            assertTrue(ms + " milliseconds", ms > 5650 && ms < 6100);
        }
        Transcript result = Speech.decode(app, wav, progress);
        assertTrue(result.text(), result.text().contains("garden"));
        assertTrue(result.text(), result.text().contains("morning"));
        assertTrue(result.text(), result.cues.size() > 1);
        int previous = 0;
        for (Transcript.Cue cue : result.cues) {
            assertTrue(cue.start >= previous && cue.end > cue.start && cue.end <= ms);
            previous = cue.end;
        }
        return result;
    }

    @Test public void stereoM4aAndMp3() throws Exception {
        for (String name : new String[]{"garden.m4a", "garden.mp3"}) {
            File target = folder.newFile();
            AudioImport.decode(fixture(name), target, progress);
            recognize(target);
        }
    }

    @Test public void quietStartVbrWithoutIndexKeepsTheLastWords() throws Exception {
        // Garden.wav encoded with ffmpeg -af adelay=120:all=1 -ar 44100
        // -ac 2 -c:a libmp3lame -q:a 5 -write_xing 0. The silent first
        // frame's bitrate substantially overstates the full clip's duration.
        File wav = folder.newFile();
        AudioImport.decode(fixture("garden-vbr-no-index.mp3"), wav, progress);
        recognize(wav);
    }

    @Test public void indexedMp3MustNotLoseTheLastFourTenthsOfASecond() throws Exception {
        File src = fixture("garden.mp3");
        try (RandomAccessFile cut = new RandomAccessFile(src, "rw")) {
            cut.setLength(cut.length() - 4000); // 80 kbps, original Info index intact
        }
        File wav = folder.newFile();
        assertThrows(IOException.class, () -> AudioImport.decode(src, wav, progress));
    }

    @Test public void missingUnindexedFramesAreNotMistakenForABitrateChange() throws Exception {
        File src = fixture("garden-vbr-no-index.mp3");
        try (RandomAccessFile damaged = new RandomAccessFile(src, "rw")) {
            damaged.seek(20000);
            damaged.write(new byte[6000]);
        }
        File wav = folder.newFile();
        assertThrows(IOException.class, () -> AudioImport.decode(src, wav, progress));
    }

    @Test public void flacMustReachItsDeclaredDuration() throws Exception {
        // Two seconds of 16 kHz mono silence, with 32 FLAC frames.
        File src = fixture("two-seconds.flac");
        File wav = folder.newFile();
        AudioImport.decode(src, wav, progress);
        assertEquals(2000, Playback.duration(wav));
        try (RandomAccessFile cut = new RandomAccessFile(src, "rw")) {
            cut.setLength(cut.length() - 7 * 11); // remove the last 400 ms
        }
        assertThrows(IOException.class, () -> AudioImport.decode(src, wav, progress));
    }

    @Test public void validAacSilenceStillDecodes() throws Exception {
        // Two seconds of stereo zero PCM encoded as 48 kHz AAC-LC.
        File wav = folder.newFile();
        AudioImport.decode(fixture("two-seconds.m4a"), wav, progress);
        assertEquals(2000, Playback.duration(wav), 50);
    }

    @Test public void overwrittenAacPacketsDoNotBecomeASilentGap() throws Exception {
        File src = fixture("garden.m4a");
        // Packets 80 through 82, leaving the container and sample sizes intact.
        try (RandomAccessFile damaged = new RandomAccessFile(src, "rw")) {
            damaged.seek(12928);
            damaged.write(new byte[13883 - 12928]);
        }
        File wav = folder.newFile();
        assertThrows(IOException.class, () -> AudioImport.decode(src, wav, progress));
    }

    @Test public void quietSpeechAndDigitalSilenceNeverRewritePlaybackAudio() throws Exception {
        File quiet = folder.newFile();
        AudioImport.read(app, null, new CancellationSignal(), quiet, progress);
        byte[] bytes = java.nio.file.Files.readAllBytes(quiet.toPath());
        for (int i = 44; i < bytes.length; i += 2) {
            int sample = ((bytes[i] & 255) | (bytes[i + 1] << 8)) / 32;
            bytes[i] = (byte) sample;
            bytes[i + 1] = (byte) (sample >> 8);
        }
        java.nio.file.Files.write(quiet.toPath(), bytes);
        assertTrue(RecognitionLevel.measure(quiet, progress) > 1);
        recognize(quiet);
        assertArrayEquals(bytes, java.nio.file.Files.readAllBytes(quiet.toPath()));
        java.util.Arrays.fill(bytes, 44, bytes.length, (byte) 0);
        java.nio.file.Files.write(quiet.toPath(), bytes);
        Transcript silence = Speech.decode(app, quiet, progress);
        assertFalse(silence.timed());
        assertEquals("", silence.text());
        assertArrayEquals(bytes, java.nio.file.Files.readAllBytes(quiet.toPath()));
    }

    @Test public void clicksAndSteadyNoiseAreNotSpeech() throws Exception {
        File file = folder.newFile();
        byte[] noise = new byte[4 * 32000];
        java.util.Random rng = new java.util.Random(137);
        for (int i = 0; i < noise.length; i += 2) {
            int sample = i % 12000 == 0 ? 1800 : rng.nextInt(91) - 45;
            noise[i] = (byte) sample;
            noise[i + 1] = (byte) (sample >> 8);
        }
        try (FileOutputStream stream = new FileOutputStream(file)) {
            stream.write(Wave.header(noise.length));
            stream.write(noise);
        }
        assertFalse(Speech.hasSpeech(app, file, 1, progress));
        assertFalse(Speech.decode(app, file, progress).timed());
        assertFalse(Speech.decode(app, file, progress, true).timed());
        assertEquals(noise.length + 44, file.length());
        assertThrows(CancellationException.class, () -> Speech.hasSpeech(app, file, 1, (s, p) -> {
            if (p > 0) throw new CancellationException();
        }));
        assertThrows(IOException.class, () -> new SileroDetector(new ByteArrayInputStream(new byte[1239740])));
    }

    @Test public void longPausesKeepLaterWordsWithoutSilentTailCaptions() throws Exception {
        File file = folder.newFile();
        int[] starts = {4, 15, 26, 37};
        try (DataInputStream in = new DataInputStream(app.getAssets().open("Garden.wav"));
             FileOutputStream out = new FileOutputStream(file)) {
            byte[] speech = new byte[Wave.locate(in)];
            in.readFully(speech);
            byte[] pcm = new byte[48 * 32000];
            for (int second : starts) System.arraycopy(speech, 0, pcm, second * 32000, speech.length);
            out.write(Wave.header(pcm.length));
            out.write(pcm);
        }
        Transcript result = Speech.decode(app, file, progress);
        int previous = 0;
        for (Transcript.Cue cue : result.cues) {
            assertTrue(cue.start >= previous && cue.end > cue.start);
            previous = cue.end;
            boolean inside = false;
            for (int second : starts) {
                if (cue.start >= second * 1000 - 450 && cue.end <= second * 1000 + 6450) inside = true;
            }
            assertTrue("Unexpected caption at " + cue.start, inside);
        }
        assertEquals(4, result.text().split("garden", -1).length - 1);
        assertEquals(4, result.text().split("morning", -1).length - 1);
        assertThrows(CancellationException.class, () -> Speech.decode(app, file, (stage, percent) -> {
            if (stage.equals("Transcribing") && percent > 0) throw new CancellationException();
        }));
        assertEquals(48 * 32000 + 44, file.length());
    }

    @Test public void wavReopenCorrectionAndDelete() throws Exception {
        File target = folder.newFile();
        AudioImport.read(app, null, new CancellationSignal(), target, progress);
        Transcript result = recognize(target);
        Journal journal = new Journal(app);
        journal.title(target, "My recording");
        journal.notes(target, "Private");
        journal.write(target, result.toggle().edit(0, "With punctuation!"));
        Journal reload = new Journal(app);
        assertEquals("My recording", reload.title(target));
        assertTrue(reload.read(target).clean);
        assertEquals("With punctuation!", reload.read(target).toggle().cues.get(0).words(false));
        assertFalse(reload.text(target).contains("Private"));
        assertTrue(reload.delete(target));
        assertEquals("", reload.notes(target));
        assertEquals("", reload.text(target));
        assertFalse(reload.read(target).timed());
    }

    @Test public void punctuationUpgradeRetainsSavedLinesAndTiming() throws Exception {
        File file = folder.newFile();
        String key = file.getName();
        app.getSharedPreferences("journal", Context.MODE_PRIVATE).edit()
            .putString(key + "text", "Book friday.\nAsk Mira!")
            .putString(key + "timeline", "[[0,1200,\"book friday\",null],[1400,2700,\"ask mirror\",\"Ask Mira!\"]]")
            .putBoolean(key + "clean", true).apply();
        Journal journal = new Journal(app);
        Transcript result = journal.read(file);
        assertTrue(result.timed());
        assertEquals("Book friday.\nAsk Mira!", result.text());
        assertEquals(1400, result.cues.get(1).start);
        assertTrue(journal.delete(file));
    }

    @Test public void canceledRetryNeverReplacesACorrection() throws Exception {
        File file = folder.newFile();
        AudioImport.read(app, null, new CancellationSignal(), file, progress);
        VoiceJobs jobs = ((BeeboApp) app.getApplicationContext()).jobs;
        jobs.journal.write(file, Transcript.untimed("Keep my text"));
        jobs.journal.notes(file, "Keep my notes");
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            jobs.retry(file);
            jobs.active.signal.cancel();
        });
        for (int wait = 0; wait < 100 && jobs.journal.status(file).isEmpty(); wait++) Thread.sleep(50);
        assertTrue(jobs.journal.status(file).contains("canceled"));
        assertEquals("Keep my text", jobs.journal.text(file));
        assertEquals("Keep my notes", jobs.journal.notes(file));
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            assertSame(file, jobs.completed);
            jobs.completed = null;
        });
        assertTrue(jobs.journal.delete(file));
    }

    @Test public void longTranscriptKeepsItsLastWordsAcrossRecognizerBoundaries() throws Exception {
        File file = folder.newFile();
        int duration;
        try (DataInputStream in = new DataInputStream(app.getAssets().open("Garden.wav"));
             FileOutputStream out = new FileOutputStream(file)) {
            byte[] speech = new byte[Wave.locate(in)];
            in.readFully(speech);
            out.write(Wave.header(speech.length * 13));
            for (int i = 0; i < 13; i++) out.write(speech);
            duration = speech.length * 13 / 32;
        }
        Transcript result = Speech.decode(app, file, progress);
        Transcript.Cue last = result.cues.get(result.cues.size() - 1);
        assertTrue(last.original, last.original.contains("morning"));
        assertTrue(last.end <= duration && last.end > duration - 1500);
        assertTrue(result.text(), result.text().split("garden", -1).length >= 13);
        int previous = 0;
        for (Transcript.Cue cue : result.cues) {
            assertTrue(cue.start >= previous && cue.end > cue.start);
            previous = cue.end;
        }
    }

    @Test public void damagedMp3DoesNotSaveOnlyItsFirstHalf() throws Exception {
        File file = fixture("garden.mp3");
        try (RandomAccessFile rw = new RandomAccessFile(file, "rw")) {
            rw.setLength(rw.length() / 2);
        }
        assertThrows(IOException.class, () -> AudioImport.decode(file, folder.newFile(), progress));
    }

    @Test public void truncatedInputRejected() throws Exception {
        File file = fixture("garden.m4a");
        try (RandomAccessFile rw = new RandomAccessFile(file, "rw")) {
            rw.setLength(rw.length() / 2);
        }
        assertThrows(IOException.class, () -> AudioImport.decode(file, folder.newFile(), progress));
    }

    @Test public void mismatchedProviderSizesCannotCreatePartialAudioOrInvalidProgress() throws Exception {
        File target = folder.newFile();
        for (long reported : new long[]{0, 1, 65535, 65537, Long.MAX_VALUE}) {
            assertThrows(IOException.class, () -> AudioImport.copy(
                new ByteArrayInputStream(new byte[65536]), reported, target, progress));
        }
        AudioImport.copy(new ByteArrayInputStream(new byte[65536]), -1, target, progress);
        assertEquals(65536, target.length());
    }

    @Test public void cancelDecoderAndRetry() throws Exception {
        File file = fixture("garden.mp3");
        File target = folder.newFile();
        assertThrows(CancellationException.class, () -> AudioImport.decode(file, target, (s, pct) -> {
            if (pct >= 20) throw new CancellationException();
        }));
        AudioImport.decode(file, target, progress);
        assertThrows(CancellationException.class, () -> Speech.decode(app, target, (s, pct) -> {
            if (pct >= 20) throw new CancellationException();
        }));
        Speech.unload();
        Speech.unload();
        recognize(target);
    }
}
