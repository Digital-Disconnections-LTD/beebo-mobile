package com.digitaldisconnections.fieldscribe;

import java.io.*;
import java.util.Arrays;
import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;
import static org.junit.Assert.*;

public class RecordingTest {
    @Rule public TemporaryFolder folder = new TemporaryFolder();
    private final Recording session = new Recording();

    private File capture(Recording.Source last) throws IOException {
        return session.capture(folder.getRoot(), new Recording.Source() {
            int remaining = 4;
            public int read(byte[] buffer, int offset, int length) {
                if (remaining-- <= 0) return last.read(buffer, offset, length);
                Arrays.fill(buffer, (byte) remaining);
                return length;
            }
        });
    }

    private void verifyAudio(File file) throws IOException {
        assertArrayEquals(new File[]{file}, folder.getRoot().listFiles());
        try (DataInputStream in = new DataInputStream(new FileInputStream(file))) {
            assertEquals(16384, Wave.locate(in));
            for (int block = 3; block >= 0; block--)
                for (int i = 0; i < 4096; i++) assertEquals(block, in.read());
            assertEquals(-1, in.read());
        }
    }

    @Test public void systemSilenceStopsAtTwentySecondsAndOnlyANewTakeCanRead() throws IOException {
        int bytes = 20 * 16000 * 2;
        int[] left = {bytes};
        File first = session.capture(folder.getRoot(), (buffer, offset, length) -> {
            assertTrue(left[0] > 0);
            int count = Math.min(length, left[0]);
            Arrays.fill(buffer, (byte) 17);
            left[0] -= count;
            if (left[0] == 0) assertTrue(session.stop(Recording.End.SILENCED));
            return count;
        });
        assertFalse(session.active());
        assertFalse(session.stop(Recording.End.BACKGROUND));
        assertTrue(Recording.notice(first).contains("silenced"));
        assertNull(session.capture(folder.getRoot(), (b,o,n) -> { throw new AssertionError(); }));
        Recording next = new Recording();
        File second = next.capture(folder.getRoot(), (b,o,n) -> {
            next.stop(Recording.End.MANUAL);
            return 64;
        });
        assertNotEquals(first, second);
        assertEquals("", Recording.notice(second));
        try (DataInputStream in = new DataInputStream(new BufferedInputStream(new FileInputStream(first)))) {
            assertEquals(bytes, Wave.locate(in));
            for (int i = 0; i < bytes; i++) assertEquals(17, in.read());
            assertEquals(-1, in.read());
        }
    }

    @Test public void restartGuidanceRequiresACompleteInterruptedTake() throws IOException {
        for (Recording.End reason : Recording.End.values()) {
            Recording take = new Recording();
            File saved = take.capture(folder.getRoot(), (b, o, n) -> {
                take.stop(reason);
                return 320;
            });
            String notice = Recording.notice(new File(saved.getPath()));
            boolean interruption = reason != Recording.End.MANUAL && reason != Recording.End.LIMIT
                && reason != Recording.End.STORAGE;
            assertEquals(interruption, notice.contains("Tap Record in the notebook"));
            assertEquals(reason != Recording.End.MANUAL, notice.contains("audio is saved"));
            try (RandomAccessFile out = new RandomAccessFile(saved, "rw")) {
                out.setLength(340);
                assertFalse(Recording.notice(saved).contains("saved"));
                out.setLength(364);
                out.writeInt(0);
                assertFalse(Recording.notice(saved).contains("Tap Record"));
            }
            assertTrue(saved.delete());
            assertFalse(Recording.notice(saved).contains("saved"));

            Recording empty = new Recording();
            empty.stop(reason);
            assertNull(empty.capture(folder.getRoot(), (b,o,n) -> { throw new AssertionError(); }));
            assertTrue(empty.emptyMessage().contains("No audio"));
            assertFalse(empty.emptyMessage().contains("Tap Record"));
        }
    }

    @Test public void deadMicrophonePreservesAudioAndWarningAfterReopen() throws IOException {
        File file = capture((b,o,n) -> -6);
        verifyAudio(file);
        assertTrue(Recording.notice(new File(file.getPath())).contains("microphone"));
        assertFalse(session.stop(Recording.End.BACKGROUND));
    }

    @Test public void stopDuringReadWinsOverErrorAndBackground() throws IOException {
        File file = capture((b,o,n) -> {
            assertTrue(session.stop(Recording.End.MANUAL));
            assertFalse(session.stop(Recording.End.BACKGROUND));
            return -3;
        });
        verifyAudio(file);
        assertEquals("", Recording.notice(file));
        assertEquals("", Recording.notice(new File("123456789.wav")));
    }

    @Test public void backgroundStopKeepsLastFrames() throws IOException {
        File file = session.capture(folder.getRoot(), (b,o,n) -> {
            session.stop(Recording.End.BACKGROUND);
            return 32;
        });
        assertEquals(76, file.length());
        assertTrue(Recording.notice(file).contains("left the app"));
    }

    @Test public void permissionRevokedDuringRead() throws IOException {
        File file = capture((b,o,n) -> { throw new SecurityException(); });
        verifyAudio(file);
        assertTrue(Recording.notice(file).contains("access"));
    }

    @Test public void readExceptionPreservesFrames() throws IOException {
        File file = capture((b,o,n) -> { throw new IllegalStateException(); });
        verifyAudio(file);
        assertTrue(Recording.notice(file).contains("interrupted"));
    }

    @Test public void noFramesNoFile() throws IOException {
        for (int result : new int[]{0, -6, 1}) {
            Recording empty = new Recording();
            assertNull(empty.capture(folder.getRoot(), (b,o,n) -> result));
            assertTrue(empty.emptyMessage().contains("No audio"));
            assertTrue(empty.emptyMessage().contains("microphone"));
            assertEquals(0, folder.getRoot().list().length);
        }
    }

    @Test public void permissionDeniedBeforeFirstRead() throws IOException {
        assertNull(session.capture(folder.getRoot(), (b,o,n) -> { throw new SecurityException(); }));
        assertTrue(session.emptyMessage().contains("access"));
        assertTrue(session.emptyMessage().contains("No audio"));
        assertEquals(0, folder.getRoot().list().length);
    }

    @Test public void immediateStopDoesNotReadOrBlameMicrophone() throws IOException {
        session.stop(Recording.End.MANUAL);
        assertNull(session.capture(folder.getRoot(), (b,o,n) -> { throw new AssertionError(); }));
        assertFalse(session.emptyMessage().contains("microphone"));
        assertEquals(0, folder.getRoot().list().length);
    }

    @Test(expected = IOException.class) public void storageFailureIsNotARecording() throws IOException {
        session.capture(folder.newFile(), (b,o,n) -> 0);
    }
}
