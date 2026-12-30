package com.digitaldisconnections.fieldscribe;

import java.io.DataInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;

/**
 * Silero VAD, copyright 2020-present Silero Team, MIT. See SILERO-LICENSE.txt.
 * Local 16 kHz streaming implementation of tinygrad_model.py and its wrapper at
 * snakers4/silero-vad@446da2ad95fc90d67a3b12e12ea3f5410b9b3ec4.
 * One instance per file. No per-frame allocations or native dependencies.
 */
final class SileroDetector {
    static final int FRAME = 512;
    private static final String SHA256 = "64cf7fecff23d5f1c4053940a94290b21959efae78b32b6e535f69758591797d";

    private final Conv conv1, conv2, conv3, conv4;
    private final float[] fourier, hiddenWeights, inputWeights, bias, output;
    private final float outputBias;

    private final float[] signal = new float[640];
    private final float[] spectrum = new float[258];
    private final float[] windows = new float[129 * 3];
    private final float[] first = new float[4 * 129], second = new float[4 * 128];
    private final float[] cell = new float[128], hidden = new float[128];
    private final float[] gates = new float[512];

    SileroDetector(InputStream in) throws IOException {
        // Use a fixed tensor layout only for this exact bundled safetensors file.
        // There is no general model parser and no way to index using untrusted metadata.
        byte[] bytes = new byte[1239740];
        new DataInputStream(in).readFully(bytes);
        if (in.read() != -1) throw new IOException("Unexpected model size");
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256").digest(bytes);
            for (int i = 0; i < digest.length; i++) {
                if ((digest[i] & 255) != Integer.parseInt(SHA256.substring(2 * i, 2 * i + 2), 16))
                    throw new IOException("Incorrect voice model");
            }
        } catch (NoSuchAlgorithmException problem) {
            throw new IOException(problem);
        }
        FloatBuffer data = ByteBuffer.wrap(bytes, 1208, 1238532).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer();
        conv1 = new Conv(data, 129, 128, 1);
        conv2 = new Conv(data, 128, 64, 2);
        conv3 = new Conv(data, 64, 64, 2);
        conv4 = new Conv(data, 64, 128, 1);
        outputBias = data.get();
        output = read(data, 128);
        bias = read(data, 512);
        for (int i = 0; i < bias.length; i++) bias[i] += data.get();
        hiddenWeights = read(data, 512 * 128);
        inputWeights = read(data, 512 * 128);
        fourier = read(data, 258 * 256);
    }

    private static float[] read(FloatBuffer data, int count) {
        float[] values = new float[count];
        data.get(values);
        return values;
    }

    // Feed 512 signed little-endian PCM samples at a time. Zero-pad only the last frame.
    float probability(byte[] pcm, int offset, int bytes, double gain) {
        for (int i = 0; i < FRAME; i++) {
            int j = offset + i * 2;
            int sample = i * 2 < bytes ? (pcm[j] & 255) | (pcm[j + 1] << 8) : 0;
            signal[i + 64] = (float) (sample * gain / 32768);
        }
        // 64 samples of context on the left and a reflected tail on the right.
        for (int i = 0; i < 64; i++) signal[576 + i] = signal[574 - i];
        for (int t = 0; t < 4; t++) {
            for (int i = 0; i < 258; i++)
                spectrum[i] = dot(fourier, i * 256, signal, t * 128, 256);
            for (int i = 0; i < 129; i++) {
                float re = spectrum[i], im = spectrum[i + 129];
                first[129 * t + i] = (float) Math.sqrt(re * re + im * im);
            }
        }
        System.arraycopy(signal, 512, signal, 0, 64);
        conv1.apply(first, 4, second);
        conv2.apply(second, 4, first);
        conv3.apply(first, 2, second);
        conv4.apply(second, 1, first);
        // LSTM input, forget, candidate and output gates.
        for (int i = 0; i < 512; i++) {
            gates[i] = bias[i] + dot(hiddenWeights, 128 * i, hidden, 0, 128)
                + dot(inputWeights, 128 * i, first, 0, 128);
        }
        float sum = outputBias;
        for (int i = 0; i < 128; i++) {
            cell[i] = sigmoid(gates[128 + i]) * cell[i]
                + sigmoid(gates[i]) * (float) Math.tanh(gates[256 + i]);
            hidden[i] = sigmoid(gates[384 + i]) * (float) Math.tanh(cell[i]);
            sum += output[i] * Math.max(0, hidden[i]);
        }
        return sigmoid(sum);
    }

    private static float sigmoid(float x) {
        return (float) (1 / (1 + Math.exp(-x)));
    }

    private static float dot(float[] weights, int w, float[] data, int offset, int length) {
        float sum = 0;
        for (int i = 0; i < length; i++) sum += weights[w + i] * data[offset + i];
        return sum;
    }

    private final class Conv {
        final int inputs, outputs, stride;
        final float[] weights, biases;
        Conv(FloatBuffer data, int inputs, int outputs, int stride) {
            this.inputs = inputs;
            this.outputs = outputs;
            this.stride = stride;
            biases = read(data, outputs);
            weights = read(data, outputs * inputs * 3);
        }

        void apply(float[] input, int frames, float[] result) {
            for (int t = 0; t < frames; t += stride) {
                int center = t * inputs;
                for (int i = 0; i < inputs; i++) {
                    int sample = center + i;
                    windows[3 * i] = t == 0 ? 0 : input[sample - inputs];
                    windows[3 * i + 1] = input[sample];
                    windows[3 * i + 2] = t + 1 >= frames ? 0 : input[sample + inputs];
                }
                for (int j = 0; j < outputs; j++) {
                    float value = biases[j] + dot(weights, j * inputs * 3, windows, 0, inputs * 3);
                    result[t / stride * outputs + j] = Math.max(0, value);
                }
            }
        }
    }
}
