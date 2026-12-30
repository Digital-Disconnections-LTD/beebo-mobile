package com.digitaldisconnections.fieldscribe;

import android.media.AudioManager;
import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

import java.io.*;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.concurrent.*;

import static org.junit.Assert.*;

public class CaptureTest {
    @Rule public TemporaryFolder directory = new TemporaryFolder();

    private static class Source implements Capture.Input {
        final CountDownLatch drained = new CountDownLatch(1);
        final byte signal;
        int remaining = 32000;
        boolean released;

        Source(int level) { signal = (byte) level; }

        @Override public int read(byte[] samples, int offset, int count) {
            if (released) fail("Read after release");
            count = Math.min(count, remaining);
            if (count == 0) drained.countDown();
            Arrays.fill(samples, offset, offset + count, signal);
            remaining -= count;
            return count;
        }

        @Override public void release() {
            assertFalse(released);
            released = true;
        }
    }

    @Test public void exactSilenceUsesConsecutiveSamplesAndResetsBetweenInputs() {
        Capture capture = new Capture();
        byte[] pcm = new byte[128008];
        Arrays.fill(pcm, (byte) 7);
        Source zero = new Source(0);
        zero.remaining = 512000;
        capture.attach(zero);
        assertEquals(127998, capture.read(pcm, 4, 127998));
        assertFalse(capture.noSound());
        assertEquals(2, capture.read(pcm, 4, 2));
        assertTrue(capture.noSound());
        capture.pause();
        assertFalse(capture.noSound());
        Source faint = new Source(0) {
            int tone;
            @Override public int read(byte[] samples, int offset, int length) {
                int count = super.read(samples, offset, length);
                if (length == 128000) samples[offset + tone++] = 1;
                return count;
            }
        };
        faint.remaining = 512000;
        capture.attach(faint);
        assertEquals(2, capture.read(pcm, 4, 2));
        assertFalse(capture.noSound());
        for (int i = 0; i < 2; i++) {
            assertEquals(128000, capture.read(pcm, 4, 128000));
            assertFalse(capture.noSound());
            assertEquals(2, capture.read(pcm, 4, 2));
            assertTrue(capture.noSound());
        }
        capture.stop(Recording.End.MANUAL);
        assertFalse(capture.noSound());
    }

    @Test public void quietHintPreservesEverySampleThroughRecovery() throws Exception {
        Capture capture = new Capture();
        Source stream = new Source(0) {
            @Override public int read(byte[] samples, int offset, int length) {
                if (remaining > 0) return super.read(samples, offset, Math.min(length, remaining));
                if (remaining == 0) {
                    assertTrue(capture.noSound());
                    assertTrue(capture.take.active());
                    remaining = -1;
                    samples[offset] = 1;
                    samples[offset + 1] = 0;
                    return 2;
                }
                assertFalse(capture.noSound());
                capture.stop(Recording.End.MANUAL);
                return 0;
            }
        };
        stream.remaining = 160000;
        capture.attach(stream);
        File saved = capture.save(directory.getRoot());
        assertTrue(stream.released);
        assertEquals("", Recording.notice(saved));
        byte[] expected = Arrays.copyOf(Wave.header(160002), 44 + 160002);
        expected[expected.length - 2] = 1;
        assertArrayEquals(expected, Files.readAllBytes(saved.toPath()));
    }

    @Test public void blockedStartAndResumeGiveActionsForTheActualCause() {
        Microphone.requireAvailable(AudioManager.MODE_NORMAL, false, false);
        Microphone.requireAvailable(AudioManager.MODE_RINGTONE, false, false);
        Microphone.Blocked call = assertThrows(Microphone.Blocked.class,
            () -> Microphone.requireAvailable(AudioManager.MODE_IN_CALL, true, true));
        Microphone.Blocked muted = assertThrows(Microphone.Blocked.class,
            () -> Microphone.requireAvailable(AudioManager.MODE_NORMAL, true, true));
        Microphone.Blocked silenced = assertThrows(Microphone.Blocked.class,
            () -> Microphone.requireAvailable(AudioManager.MODE_NORMAL, false, true));
        assertTrue(call.start.contains("call ends"));
        assertTrue(call.resume.contains("call ends"));
        assertTrue(muted.start.contains("Unmute"));
        assertTrue(muted.resume.contains("Unmute"));
        assertTrue(silenced.start.contains("Android silenced"));
        assertTrue(silenced.resume.contains("Android silenced"));
        for (Microphone.Blocked failure : new Microphone.Blocked[]{call, muted, silenced}) {
            assertTrue(failure.start.contains("Record"));
            assertTrue(failure.resume.contains("Resume"));
            assertTrue(failure.resume.contains("Finish"));
            assertFalse(failure.start.contains("access"));
            assertFalse(failure.resume.contains("access"));
        }
    }

    @Test public void ringingIsNotAnAnsweredCallAndGlobalMuteIsIndependent() {
        assertNull(Microphone.interruption(AudioManager.MODE_NORMAL, false));
        assertNull(Microphone.interruption(AudioManager.MODE_RINGTONE, false));
        assertEquals(Recording.End.SILENCED, Microphone.interruption(AudioManager.MODE_NORMAL, true));
        assertEquals(Recording.End.SILENCED, Microphone.interruption(AudioManager.MODE_RINGTONE, true));
        for (int mode : new int[]{AudioManager.MODE_IN_CALL, AudioManager.MODE_IN_COMMUNICATION,
                AudioManager.MODE_CALL_REDIRECT, AudioManager.MODE_COMMUNICATION_REDIRECT,
                AudioManager.MODE_CALL_SCREENING}) {
            assertEquals(Recording.End.CALL, Microphone.interruption(mode, false));
            assertEquals(Recording.End.CALL, Microphone.interruption(mode, true));
        }
    }

    @Test public void callOrMuteOmitsDisputedPcmWithoutWaitingForACallback() throws Exception {
        for (boolean muted : new boolean[]{true, false}) {
            Capture capture = new Capture();
            Source input = new Source(17) {
                int reads;
                @Override public int read(byte[] samples, int offset, int count) {
                    if (++reads > 3) fail("Unexpected read after interruption");
                    Arrays.fill(samples, offset, offset + count, reads == 3 ? (byte) 91 : signal);
                    return count;
                }
                @Override public Recording.End interruption() {
                    if (reads == 1) return Microphone.interruption(AudioManager.MODE_RINGTONE, false);
                    if (reads == 2) return Microphone.interruption(AudioManager.MODE_NORMAL, false);
                    return Microphone.interruption(muted ? AudioManager.MODE_NORMAL : AudioManager.MODE_IN_CALL, muted);
                }
            };
            capture.attach(input);
            File saved = capture.save(directory.getRoot());
            assertTrue(input.released);
            assertFalse(capture.take.active());
            assertEquals(256, capture.take.elapsedMs());
            assertTrue(Recording.notice(saved).contains(muted ? "silenced" : "call audio"));
            assertTrue(Recording.notice(saved).contains("Tap Record"));
            byte[] data = Files.readAllBytes(saved.toPath());
            assertEquals(44 + 8192, data.length);
            for (int i = 44; i < data.length; i++) assertEquals(17, data[i]);
            assertThrows(IllegalStateException.class, () -> capture.attach(new Source(0)));
        }
    }

    @Test(timeout = 2000) public void callCanInterruptStalledInputWithoutCreatingARecording() throws Exception {
        Capture capture = new Capture();
        Source input = new Source(0) {
            @Override public Recording.End interruption() { return Recording.End.CALL; }
        };
        input.remaining = 0;
        capture.attach(input);
        assertNull(capture.save(directory.getRoot()));
        assertTrue(input.released);
        assertTrue(capture.take.emptyMessage().contains("No audio"));
        assertFalse(capture.take.emptyMessage().contains("saved"));
        assertEquals(0, directory.getRoot().list().length);
    }

    @Test public void silencingDuringModeCheckDiscardsTheUnverifiedBlock() throws Exception {
        Capture capture = new Capture();
        Source source = new Source(20) {
            int checks;
            @Override public Recording.End interruption() {
                if (++checks == 2) capture.silenced(this);
                return null;
            }
        };
        capture.attach(source);
        File saved = capture.save(directory.getRoot());
        assertTrue(Recording.notice(saved).contains("silenced"));
        assertEquals(44 + 4096, saved.length());
    }

    @Test(timeout = 5000) public void delayedSystemQueryCannotStopAnInputAttachedAfterPause() throws Exception {
        Capture capture = new Capture();
        CountDownLatch checking = new CountDownLatch(1), answer = new CountDownLatch(1);
        Source stale = new Source(41) {
            @Override public Recording.End interruption() {
                checking.countDown();
                try { assertTrue(answer.await(2, TimeUnit.SECONDS)); }
                catch (InterruptedException e) { throw new AssertionError(e); }
                return Recording.End.CALL;
            }
        };
        Source next = new Source(7);
        capture.attach(stale);
        ExecutorService writer = Executors.newSingleThreadExecutor();
        try {
            Future<File> result = writer.submit(() -> capture.save(directory.getRoot()));
            assertTrue(checking.await(2, TimeUnit.SECONDS));
            capture.pause();
            assertTrue(stale.released);
            capture.attach(next);
            answer.countDown();
            assertTrue(next.drained.await(2, TimeUnit.SECONDS));
            capture.stop(Recording.End.MANUAL);
            File saved = result.get(2, TimeUnit.SECONDS);
            assertEquals("", Recording.notice(saved));
            byte[] data = Files.readAllBytes(saved.toPath());
            assertEquals(44 + 32000, data.length);
            for (int i = 44; i < data.length; i++) assertEquals(7, data[i]);
        } finally {
            answer.countDown();
            capture.stop(Recording.End.MANUAL);
            writer.shutdownNow();
        }
    }

    @Test public void pauseReleasesInputAndResumesOnlyWithANewSource() throws Exception {
        Capture capture = new Capture();
        Source first = new Source(17);
        Source second = new Source(64);
        capture.attach(first);
        ExecutorService writer = Executors.newSingleThreadExecutor();
        try {
            Future<File> output = writer.submit(() -> capture.save(directory.getRoot()));
            assertTrue(first.drained.await(2, TimeUnit.SECONDS));
            assertEquals(1000, capture.take.elapsedMs());
            assertEquals(0x1111, capture.take.readPeak());
            assertEquals(0, capture.take.readPeak());
            assertEquals(1000, capture.mark());
            assertEquals(-1, capture.mark());
            capture.pause();
            assertTrue(first.released);
            assertTrue(capture.paused());
            assertEquals(-1, capture.mark());
            assertFalse(output.isDone());
            capture.attach(second);
            capture.silenced(first);
            assertTrue(second.drained.await(2, TimeUnit.SECONDS));
            assertEquals(2000, capture.take.elapsedMs());
            assertEquals(2000, capture.mark());
            assertEquals(Arrays.asList(1000, 2000), capture.markers());
            capture.silenced(second);
            File file = output.get(2, TimeUnit.SECONDS);
            assertTrue(second.released);
            assertTrue(Recording.notice(file).contains("silenced"));
            assertEquals(64044L, file.length());
            assertThrows(IllegalStateException.class, () -> capture.attach(new Source(32)));
            byte[] data = Files.readAllBytes(file.toPath());
            for (int i = 44; i < data.length; i++) assertEquals(i < 32044 ? 17 : 64, data[i]);
        } finally {
            capture.stop(Recording.End.MANUAL);
            writer.shutdownNow();
        }
    }

    @Test public void backgroundWhilePausedFinishesImmediately() throws Exception {
        Capture capture = new Capture();
        Source first = new Source(25);
        capture.attach(first);
        ExecutorService writer = Executors.newSingleThreadExecutor();
        try {
            Future<File> output = writer.submit(() -> capture.save(directory.getRoot()));
            assertTrue(first.drained.await(2, TimeUnit.SECONDS));
            capture.pause();
            capture.stop(Recording.End.BACKGROUND);
            File file = output.get(2, TimeUnit.SECONDS);
            assertTrue(Recording.notice(file).contains("left the app"));
            assertEquals(32044L, file.length());
        } finally {
            writer.shutdownNow();
        }
    }

    @Test(timeout = 6500) public void stalledInputEndsWhileActualSilenceStillCounts() throws Exception {
        Capture capture = new Capture();
        Source quiet = new Source(0);
        capture.attach(quiet);
        File saved = capture.save(directory.getRoot());
        assertTrue(quiet.released);
        assertEquals(32044L, saved.length());
        assertEquals(1000, capture.take.elapsedMs());
        assertEquals(0, capture.take.readPeak());
        assertTrue(Recording.notice(saved).contains("microphone"));
    }

    @Test public void processDeathRecoveryRepairsOnlyOurPcmAndDropsAnyHalfSample() throws Exception {
        File part = directory.newFile("note-123.part");
        try (FileOutputStream out = new FileOutputStream(part)) {
            out.write(Wave.header(0));
            out.write(new byte[]{1, 2, 3, 4, 5});
        }
        File saved = Recording.recover(part);
        assertEquals("note-123-recovered.wav", saved.getName());
        assertFalse(part.exists());
        try (DataInputStream in = new DataInputStream(new FileInputStream(saved))) {
            assertEquals(4, Wave.locate(in));
            assertEquals(0x01020304, in.readInt());
            assertEquals(-1, in.read());
        }
        assertTrue(Recording.notice(saved).contains("interrupted"));
        assertNull(Recording.recover(directory.newFile("import-123.part")));
        File invalid = directory.newFile("note-broken.part");
        Files.write(invalid.toPath(), new byte[100]);
        assertThrows(IOException.class, () -> Recording.recover(invalid));
        assertTrue(invalid.exists());
    }
}
