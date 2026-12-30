package com.digitaldisconnections.fieldscribe;

import android.annotation.SuppressLint;
import android.content.Context;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioRecord;
import android.media.AudioRecordingConfiguration;
import android.media.MediaRecorder;

import java.util.List;

final class Microphone extends AudioManager.AudioRecordingCallback implements Capture.Input {
    private final Capture capture;
    private final AudioManager audio;
    private final AudioRecord recorder;
    private boolean registered;

    @SuppressLint("MissingPermission") // Only opened after the Activity checks RECORD_AUDIO.
    Microphone(Context app, Capture capture) {
        this.capture = capture;
        audio = app.getSystemService(AudioManager.class);
        requireAvailable(audio);
        int channel = AudioFormat.CHANNEL_IN_MONO;
        int pcm = AudioFormat.ENCODING_PCM_16BIT;
        int size = Math.max(32000, AudioRecord.getMinBufferSize(16000, channel, pcm));
        recorder = new AudioRecord(MediaRecorder.AudioSource.MIC, 16000, channel, pcm, size);
        try {
            recorder.registerAudioRecordingCallback(app.getMainExecutor(), this);
            registered = true;
            recorder.startRecording();
            AudioRecordingConfiguration active = recorder.getActiveRecordingConfiguration();
            requireAvailable(audio.getMode(), audio.isMicrophoneMute(), active != null && active.isClientSilenced());
            if (recorder.getRecordingState() != AudioRecord.RECORDSTATE_RECORDING) throw new IllegalStateException();
            capture.attach(this);
        } catch (RuntimeException unavailable) {
            release();
            throw unavailable;
        }
    }

    // Some providers keep delivering real PCM and report client silencing only
    // after hangup. Ringing alone does not mean the call has been answered.
    static Recording.End interruption(int mode, boolean muted) {
        if (mode == AudioManager.MODE_IN_CALL || mode == AudioManager.MODE_IN_COMMUNICATION
            || mode == AudioManager.MODE_CALL_REDIRECT || mode == AudioManager.MODE_COMMUNICATION_REDIRECT
            || mode == AudioManager.MODE_CALL_SCREENING) return Recording.End.CALL;
        return muted ? Recording.End.SILENCED : null;
    }

    @Override public Recording.End interruption() {
        return interruption(audio.getMode(), audio.isMicrophoneMute());
    }

    static final class Blocked extends IllegalStateException {
        final String start, resume;

        Blocked(String start, String resume) {
            this.start = start;
            this.resume = resume;
        }
    }

    static void requireAvailable(AudioManager audio) {
        requireAvailable(audio.getMode(), audio.isMicrophoneMute(), false);
    }

    static void requireAvailable(int mode, boolean muted, boolean silenced) {
        if (interruption(mode, muted) == Recording.End.CALL) throw new Blocked(
            "Call audio is active. Tap Record when the call ends.",
            "Call audio is active. Tap Resume when the call ends, or tap Finish.");
        if (muted) throw new Blocked(
            "The microphone is muted. Unmute it, then tap Record.",
            "The microphone is muted. Unmute it and tap Resume, or tap Finish.");
        if (silenced) throw new Blocked(
            "Android silenced the microphone. Tap Record when it’s available again.",
            "Android silenced the microphone. Try Resume later, or tap Finish.");
    }

    // Android can keep delivering full silent buffers when a call owns the microphone.
    @Override public void onRecordingConfigChanged(List<AudioRecordingConfiguration> configs) {
        for (AudioRecordingConfiguration config : configs) {
            if (config.isClientSilenced()) {
                capture.silenced(this);
                return;
            }
        }
    }

    @Override public int read(byte[] samples, int offset, int length) {
        return recorder.read(samples, offset, length, AudioRecord.READ_NON_BLOCKING);
    }

    @Override public void release() {
        if (registered) {
            try { recorder.unregisterAudioRecordingCallback(this); }
            catch (RuntimeException ignored) { /* Input may have been disconnected. */ }
        }
        try { recorder.stop(); }
        catch (RuntimeException ignored) { /* Android may already have stopped it. */ }
        recorder.release();
    }
}
