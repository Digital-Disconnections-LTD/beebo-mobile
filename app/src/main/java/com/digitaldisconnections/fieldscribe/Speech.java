package com.digitaldisconnections.fieldscribe;

import android.content.Context;

import android.content.res.AssetFileDescriptor;

import ai.onnxruntime.OrtException;

import java.io.BufferedInputStream;
import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;

final class Speech {
    private static NemoDecoder model;

    // Normal jobs require 160 ms of continuous voice. A manual retry after
    // a blank result can use 96 ms. Neither path changes the source audio.
    static boolean hasSpeech(Context app, File file, double gain, Progress job) throws IOException {
        return hasSpeech(app, file, gain, job, 5);
    }

    private static boolean hasSpeech(Context app, File file, double gain, Progress job, int required) throws IOException {
        job.update("Listening for speech", 0);
        SileroDetector detector;
        try (InputStream model = app.getAssets().open("silero_vad_16k.safetensors")) {
            detector = new SileroDetector(model);
        }
        try (DataInputStream input = new DataInputStream(new BufferedInputStream(new FileInputStream(file)))) {
            int total = Wave.locate(input), run = 0;
            byte[] frame = new byte[SileroDetector.FRAME * 2];
            for (int done = 0; done < total; done += frame.length) {
                int size = Math.min(frame.length, total - done);
                if (done % 32768 == 0) job.update("Listening for speech", (int) (100L * done / total));
                input.readFully(frame, 0, size);
                if (detector.probability(frame, 0, size, gain) >= 0.5f) {
                    if (++run == required) return true;
                } else run = 0;
            }
        }
        return false;
    }

    // The signed APK is the only source of weights. Map its stored asset
    // directly to avoid a 46 MB Java heap allocation or a second disk copy.
    private static NemoDecoder load(Context app) throws IOException, OrtException {
        if (model != null) return model;
        try (AssetFileDescriptor fd = app.getAssets().openFd("nemo/model.int8.onnx");
             FileInputStream input = new FileInputStream(fd.getFileDescriptor());
             InputStream vocab = app.getAssets().open("nemo/tokens.txt")) {
            ByteBuffer weights = input.getChannel().map(FileChannel.MapMode.READ_ONLY,
                fd.getStartOffset(), fd.getDeclaredLength());
            model = new NemoDecoder(weights, vocab);
            LegacySpeechCache.remove(app.getNoBackupFilesDir());
            return model;
        }
    }

    // One serial worker owns the native model. A single file-level voice check
    // keeps later words eligible even after a long gap or a change of speaker.
    static Transcript decode(Context app, File file, Progress job) throws Exception {
        return decode(app, file, job, false);
    }

    static synchronized Transcript decode(Context app, File file, Progress job, boolean quietRetry) throws Exception {
        double gain = RecognitionLevel.measure(file, job);
        if (gain == 0 || !hasSpeech(app, file, gain, job, quietRetry ? 3 : 5))
            return new Transcript.Builder(0).build();
        job.update("Preparing transcription", -1);
        NemoDecoder local = load(app);
        try (DataInputStream input = new DataInputStream(new BufferedInputStream(new FileInputStream(file)))) {
            int total = Wave.locate(input) / 2;
            Transcript.Builder result = new Transcript.Builder(total / 16);
            SpeechWindow window = new SpeechWindow();
            for (int done = 0; done < total;) {
                job.update("Transcribing", (int) (100L * done / total));
                int count = window.read(input, total - done, gain);
                window.observe(result, count, gain);
                if (window.audible(count)) {
                    TimedWords words = new TimedWords(result, done / 16, count / 16);
                    local.decode(window.samples(), count, words);
                    words.finish();
                }
                done += count;
                window.advance(count);
            }
            job.update("Transcribing", 100);
            return result.build();
        }
    }

    static synchronized void unload() {
        if (model == null) return;
        try {
            model.close();
        } catch (OrtException ignored) {
            // The next job always creates a fresh session.
        } finally {
            model = null;
        }
    }
}
