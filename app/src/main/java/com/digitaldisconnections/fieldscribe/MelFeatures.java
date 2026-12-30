package com.digitaldisconnections.fieldscribe;

import java.util.Arrays;

/** 16 kHz mono to the normalized Slaney filter bank expected by the English NeMo CTC model. */
final class MelFeatures {
    static final int CHANNELS = 80;
    private static final int WINDOW = 400, HOP = 160, FFT = 512;
    private final float[] window = new float[WINDOW];
    private final int[] reverse = new int[FFT];
    private final float[] cos = new float[FFT / 2], sin = new float[FFT / 2];
    private final int[] firstBin = new int[CHANNELS];
    private final float[][] filters = new float[CHANNELS][];
    private final float[] real = new float[FFT], imag = new float[FFT];

    MelFeatures() {
        for (int i = 0; i < FFT; i++) {
            reverse[i] = Integer.reverse(i) >>> (32 - Integer.numberOfTrailingZeros(FFT));
            if (i < WINDOW) window[i] = (float) (0.5 - 0.5 * Math.cos(2 * Math.PI * i / WINDOW));
            if (i < FFT / 2) {
                cos[i] = (float) Math.cos(-2 * Math.PI * i / FFT);
                sin[i] = (float) Math.sin(-2 * Math.PI * i / FFT);
            }
        }
        double step = Math.log(6.4) / 27;
        double[] point = new double[CHANNELS + 2];
        for (int i = 0; i < point.length; i++) {
            double mel = i * (15 + Math.log(8) / step) / (CHANNELS + 1);
            double hz = mel < 15 ? mel * 1000 / 15 : 1000 * Math.exp((mel - 15) * step);
            point[i] = hz;
        }
        for (int i = 0; i < CHANNELS; i++) {
            double left = point[i], center = point[i + 1], right = point[i + 2];
            double spacing = 16000.0 / FFT;
            int begin = (int) Math.ceil(left / spacing);
            int end = (int) Math.floor(right / spacing);
            firstBin[i] = begin;
            float[] weights = filters[i] = new float[end - begin + 1];
            for (int k = begin; k <= end; k++) {
                double hz = k * spacing;
                double slope = Math.min((hz - left) / (center - left), (right - hz) / (right - center));
                weights[k - begin] = (float) (2 * Math.max(0, slope) / (right - left));
            }
        }
    }

    // Layout [1, channels, frames]. Short windows reflect at the original recording edges.
    float[] extract(float[] samples, int length) {
        int frames = (length + HOP / 2) / HOP;
        if (frames == 0) return new float[0];
        float[] data = new float[CHANNELS * frames];
        for (int frame = 0; frame < frames; frame++) {
            int offset = frame * HOP + HOP / 2 - WINDOW / 2;
            Arrays.fill(real, 0);
            Arrays.fill(imag, 0);
            float previous = 0;
            for (int i = 0; i < WINDOW; i++) {
                int j = offset + i;
                while (j < 0 || j >= length) j = j < 0 ? -j - 1 : 2 * length - j - 1;
                float value = samples[j];
                if (i == 0) previous = value;
                real[reverse[i]] = window[i] * (value - 0.97f * previous);
                previous = value;
            }
            spectrum();
            for (int c = 0; c < CHANNELS; c++) {
                float power = 0;
                float[] weights = filters[c];
                int start = firstBin[c];
                for (int j = 0; j < weights.length; j++) power += weights[j] * real[start + j];
                data[c * frames + frame] = (float) Math.log(Math.max(power, Math.ulp(1f)));
            }
        }
        for (int c = 0; c < CHANNELS; c++) {
            int start = c * frames, end = start + frames;
            double sum = 0;
            for (int j = start; j < end; j++) sum += data[j];
            double mean = sum / frames;
            double squares = 0;
            for (int j = start; j < end; j++) {
                double centered = data[j] - mean;
                squares += centered * centered;
            }
            double scale = 1 / (Math.sqrt(squares / frames) + 1e-5);
            for (int j = start; j < end; j++) data[j] = (float) ((data[j] - mean) * scale);
        }
        return data;
    }

    // Iterative radix-2 FFT. Input samples were placed in bit-reversed order above.
    private void spectrum() {
        for (int width = 2; width <= FFT; width *= 2) {
            int half = width / 2, step = FFT / width;
            for (int base = 0; base < FFT; base += width) {
                for (int i = base, k = 0; i < base + half; i++, k += step) {
                    int j = i + half;
                    float x = real[j] * cos[k] - imag[j] * sin[k];
                    float y = real[j] * sin[k] + imag[j] * cos[k];
                    real[j] = real[i] - x;
                    imag[j] = imag[i] - y;
                    real[i] += x;
                    imag[i] += y;
                }
            }
        }
        for (int i = 0; i <= FFT / 2; i++) real[i] = real[i] * real[i] + imag[i] * imag[i];
    }
}
