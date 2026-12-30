package com.digitaldisconnections.fieldscribe;

import java.io.File;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.util.Arrays;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

final class Recording {
    interface Source { int read(byte[] buffer, int offset, int length); }

    enum End {
        MANUAL("", ""),
        BACKGROUND("-background", "Recording stopped when you left the app."),
        MICROPHONE("-interrupted", "Recording interrupted. The microphone stopped responding."),
        CALL("-call", "Recording stopped because call audio was active."),
        SILENCED("-silenced", "Recording stopped because Android silenced the microphone."),
        PERMISSION("-permission", "Recording interrupted. Check microphone access."),
        STORAGE("-storage", "Recording stopped because storage is low."),
        RECOVERED("-recovered", "Recording interrupted."),
        LIMIT("-limit", "Recording reached the two-hour limit.");

        final String suffix, reason;
        End(String suffix, String reason) {
            this.suffix = suffix;
            this.reason = reason;
        }
    }

    private final AtomicReference<End> end = new AtomicReference<>();

    private final AtomicInteger peak = new AtomicInteger();
    private volatile int bytes;

    int elapsedMs() { return bytes / 32; }
    int readPeak() { return peak.getAndSet(0); }

    private void measure(byte[] samples, int count) {
        int max = 0;
        for (int i = 0; i < count; i += 2)
            max = Math.max(max, Math.abs((samples[i] & 255) | (samples[i + 1] << 8)));
        peak.accumulateAndGet(max, Math::max);
    }

    // AudioRecord.stop() can make a pending read return an error. The first stop wins.
    boolean stop(End reason) { return end.compareAndSet(null, reason); }
    boolean active() { return end.get() == null; }

    // The file name commits the reason and the audio together. Legacy names stay valid.
    static String notice(File file) {
        for (End reason : End.values()) {
            if (reason == End.MANUAL || !file.getName().endsWith(reason.suffix + ".wav")) continue;
            if (!completeTake(file)) return reason.reason + " The recording is incomplete or unavailable.";
            String saved = reason.reason + " Your audio is saved.";
            if (reason == End.LIMIT || reason == End.STORAGE) return saved;
            return saved + " Tap Record in the notebook to start a new note.";
        }
        return "";
    }

    // A recovered name alone cannot promise a usable take. Capture and recovery
    // both commit the same 44-byte PCM header, so verification is constant size.
    private static boolean completeTake(File file) {
        try (RandomAccessFile audio = new RandomAccessFile(file, "r")) {
            long bytes = audio.length() - 44;
            if (bytes <= 0 || bytes > Wave.MAX || bytes % 2 != 0) return false;
            byte[] header = new byte[44];
            audio.readFully(header);
            return Arrays.equals(header, Wave.header((int) bytes));
        } catch (IOException | SecurityException unavailable) {
            return false;
        }
    }

    String emptyMessage() {
        End reason = end.get();
        return (reason == End.MANUAL ? "" : reason.reason + " ") + "No audio was captured. Try recording again.";
    }

    File capture(File folder, Source source) throws IOException {
        File temp = File.createTempFile("note-", ".part", folder);
        try {
            int size = 0;
            int nextSpaceCheck = 0;
            try (RandomAccessFile out = new RandomAccessFile(temp, "rw")) {
                out.write(Wave.header(0));
                byte[] buffer = new byte[4096];
                while (active() && size < Wave.MAX) {
                    if (size >= nextSpaceCheck) {
                        if (folder.getUsableSpace() < 8 * 1024 * 1024) {
                            stop(End.STORAGE);
                            break;
                        }
                        nextSpaceCheck = size + 1024 * 1024;
                    }
                    int request = Math.min(buffer.length, Wave.MAX - size);
                    int count;
                    try {
                        count = source.read(buffer, 0, request);
                    } catch (SecurityException denied) {
                        stop(End.PERMISSION);
                        break;
                    } catch (RuntimeException unavailable) {
                        stop(End.MICROPHONE);
                        break;
                    }
                    if (count <= 0 || count > request || count % 2 != 0) {
                        stop(End.MICROPHONE);
                        break;
                    }
                    out.write(buffer, 0, count);
                    size += count;
                    bytes = size;
                    measure(buffer, count);
                }
                if (size == 0) return null;
                if (size == Wave.MAX) stop(End.LIMIT);
                out.seek(0);
                out.write(Wave.header(size));
                out.getFD().sync();
            }
            String name = temp.getName().replace(".part", end.get().suffix + ".wav");
            File saved = new File(folder, name);
            if (saved.exists() || !temp.renameTo(saved)) throw new IOException();
            return saved;
        } finally {
            // An interrupted header write should leave recoverable PCM, never an empty note.
            if (temp.length() <= 44) temp.delete();
        }
    }

    // Only run at process start, before any capture can own a note-*.part file.
    static File recover(File part) throws IOException {
        String name = part.getName();
        if (!name.startsWith("note-") || !name.endsWith(".part")) return null;
        if (part.length() < 46) {
            part.delete();
            return null;
        }
        if (part.length() > 44L + Wave.MAX) throw new IOException();
        int size = ((int) part.length() - 44) & ~1;
        try (RandomAccessFile data = new RandomAccessFile(part, "rw")) {
            byte[] header = new byte[44];
            data.readFully(header);
            if (!Arrays.equals(header, Wave.header(0)) && !Arrays.equals(header, Wave.header(size)))
                throw new IOException();
            data.setLength(44L + size);
            data.seek(0);
            data.write(Wave.header(size));
            data.getFD().sync();
        }
        File saved = new File(part.getParentFile(), name.replace(".part", End.RECOVERED.suffix + ".wav"));
        if (saved.exists() || !part.renameTo(saved)) throw new IOException();
        return saved;
    }
}
