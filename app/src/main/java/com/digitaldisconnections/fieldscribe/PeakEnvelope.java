package com.digitaldisconnections.fieldscribe;

import java.io.DataInputStream;
import java.io.IOException;
import java.io.InterruptedIOException;

/** Full timeline, independent of sample rate display density. No audio cache. */
final class PeakEnvelope {
    final float[] levels;
    final int durationMs;

    PeakEnvelope(DataInputStream input, int columns) throws IOException {
        int bytes = Wave.locate(input);
        durationMs = bytes / 32;
        levels = new float[columns];
        byte[] block = new byte[32768];
        int max = 1;
        // Keep integer division outside the sample loop.  Long notes exceed
        // the range of int when multiplied by the number of display bars.
        int offset = 0;
        for (int i = 0; i < columns; i++) {
            int end = (int) ((long) (i + 1) * (bytes / 2) / columns) * 2;
            int peak = 0;
            while (offset < end) {
                if (Thread.currentThread().isInterrupted()) throw new InterruptedIOException();
                int size = Math.min(end - offset, block.length);
                input.readFully(block, 0, size);
                for (int j = 0; j < size; j += 2) {
                    int sample = (block[j] & 255) | (block[j + 1] << 8);
                    peak = Math.max(peak, Math.abs(sample));
                }
                offset += size;
            }
            levels[i] = peak;
            max = Math.max(max, peak);
        }
        for (int i = 0; i < columns; i++) levels[i] = (float) Math.sqrt(levels[i] / max);
    }
}
