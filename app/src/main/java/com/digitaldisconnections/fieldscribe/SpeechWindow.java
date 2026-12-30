package com.digitaldisconnections.fieldscribe;

import java.io.DataInputStream;
import java.io.IOException;

/** Consecutive windows of 16 kHz mono PCM. Never pad, repeat or skip source samples. */
final class SpeechWindow {
    private static final int MAX = 12 * 16000;
    private static final int SEARCH = 3500 * 16;
    private static final int RADIUS = 80 * 16;
    private static final int STEP = 20 * 16;
    private final byte[] pcm = new byte[2 * (MAX + RADIUS)];
    private final float[] samples = new float[MAX + RADIUS];
    private int buffered;

    // Read a little past the latest candidate to measure a centered 160 ms
    // energy band. A tie chooses the latest split, leaving at least 1 s ahead.
    int read(DataInputStream in, int remaining, double gain) throws IOException {
        int count = Math.min(remaining, samples.length);
        in.readFully(pcm, buffered * 2, (count - buffered) * 2);
        for (int i = buffered; i < count; i++) {
            int sample = (pcm[i * 2] & 255) | (pcm[i * 2 + 1] << 8);
            samples[i] = (float) (sample / 32768f * gain);
        }
        buffered = count;
        if (remaining <= MAX) return remaining;
        int split = MAX - SEARCH;
        double best = Double.POSITIVE_INFINITY;
        for (int i = split; i < MAX && i + 16000 <= remaining; i += STEP) {
            double energy = 0;
            for (int j = i - RADIUS; j < i + RADIUS; j++) energy += samples[j] * samples[j];
            if (energy <= best) {
                split = i;
                best = energy;
            }
        }
        return split;
    }

    float[] samples() { return samples; }

    boolean audible(int count) {
        // A short all-zero tail can produce a spurious CTC token.
        for (int i = 0; i < count; i++) if (samples[i] != 0) return true;
        return false;
    }

    void observe(Transcript.Builder builder, int count, double gain) {
        RecognitionLevel.apply(pcm, count * 2, gain);
        builder.observe(pcm, count * 2);
    }

    void advance(int count) {
        buffered -= count;
        System.arraycopy(pcm, count * 2, pcm, 0, buffered * 2);
        System.arraycopy(samples, count, samples, 0, buffered);
    }
}
