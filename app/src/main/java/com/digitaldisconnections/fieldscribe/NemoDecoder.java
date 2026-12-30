package com.digitaldisconnections.fieldscribe;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.nio.ByteBuffer;
import java.nio.FloatBuffer;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;

import ai.onnxruntime.OnnxTensor;
import ai.onnxruntime.OrtEnvironment;
import ai.onnxruntime.OrtException;
import ai.onnxruntime.OrtSession;

/** One single-thread CPU session for the serial recognition worker. */
final class NemoDecoder implements AutoCloseable {
    private static final int BLANK = 1024;
    private final String[] pieces = new String[BLANK + 1];
    private final MelFeatures features = new MelFeatures();
    private final OrtEnvironment env = OrtEnvironment.getEnvironment();
    private final OrtSession session;

    interface Consumer { void accept(String piece, int startMs); }

    NemoDecoder(ByteBuffer model, InputStream vocabulary) throws IOException, OrtException {
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(vocabulary, StandardCharsets.UTF_8))) {
            for (int i = 0; i < pieces.length; i++) {
                String line = reader.readLine();
                if (line == null || !line.endsWith(" " + i)) throw new IOException("Invalid vocabulary");
                pieces[i] = line.substring(0, line.lastIndexOf(' ')).replace('▁', ' ');
            }
        }
        try (OrtSession.SessionOptions options = new OrtSession.SessionOptions()) {
            options.setIntraOpNumThreads(1);
            options.setInterOpNumThreads(1);
            options.setMemoryPatternOptimization(false);
            options.setCPUArenaAllocator(false);
            session = env.createSession(model, options);
        }
    }

    void decode(float[] audio, int length, Consumer out) throws OrtException {
        float[] data = features.extract(audio, length);
        long frames = data.length / MelFeatures.CHANNELS;
        if (frames == 0) return;
        try (OnnxTensor signal = OnnxTensor.createTensor(env, FloatBuffer.wrap(data),
                        new long[]{1, MelFeatures.CHANNELS, frames});
             OnnxTensor count = OnnxTensor.createTensor(env, new long[]{frames})) {
            Map<String, OnnxTensor> inputs = new HashMap<>();
            inputs.put("audio_signal", signal);
            inputs.put("length", count);
            try (OrtSession.Result result = session.run(inputs)) {
                FloatBuffer scores = ((OnnxTensor) result.get(0)).getFloatBuffer();
                int previous = BLANK;
                for (int t = 0; scores.hasRemaining(); t++) {
                    float best = scores.get();
                    int id = 0;
                    for (int i = 1; i <= BLANK; i++) {
                        float next = scores.get();
                        if (next > best) { best = next; id = i; }
                    }
                    if (id != BLANK && id != 0 && id != previous) out.accept(pieces[id], t * 40);
                    previous = id;
                }
            }
        }
    }

    @Override public void close() throws OrtException { session.close(); }
}
