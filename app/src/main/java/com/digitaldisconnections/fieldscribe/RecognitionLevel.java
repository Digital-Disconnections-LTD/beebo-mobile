package com.digitaldisconnections.fieldscribe;

import java.io.BufferedInputStream;
import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;

/** Measure a single gain for the recognition copy, never for playback or export. */
final class RecognitionLevel {
    // Preserve ordinary levels. On quiet files, leave peak headroom and
    // cap amplification at 16x so adjacent chunks never pump independently.
    private static final int QUIET_PEAK = 4095;
    static double measure(File file, Progress task) throws IOException {
        try (DataInputStream in = new DataInputStream(new BufferedInputStream(new FileInputStream(file)))) {
            byte[] chunk = new byte[65536];
            int total = Wave.locate(in), peak = 0;
            for (int left = total; left > 0;) {
                int size = Math.min(left, chunk.length);
                task.update("Checking audio", (int) (100L * (total - left) / total));
                in.readFully(chunk, 0, size);
                for (int i = 0; i < size; i += 2) {
                    int value = (chunk[i] & 255) | (chunk[i + 1] << 8);
                    peak = Math.max(peak, Math.abs(value));
                    if (peak > QUIET_PEAK) return 1;
                }
                left -= size;
            }
            return peak == 0 ? 0 : Math.min(16, 23000.0 / peak);
        }
    }

    static void apply(byte[] chunk, int size, double gain) {
        if (gain <= 1) return;
        for (int i = 0; i < size; i += 2) {
            int sample = (chunk[i] & 255) | (chunk[i + 1] << 8);
            int scaled = (int) Math.rint(sample * gain);
            chunk[i] = (byte) scaled;
            chunk[i + 1] = (byte) (scaled >> 8);
        }
    }
}
