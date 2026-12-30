package com.digitaldisconnections.fieldscribe;

import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;

/**
 * The writer owns a take. Pause detaches the microphone and keeps the writer
 * waiting, while any terminal reason wakes it to finish the file exactly once.
 */
final class Capture implements Recording.Source {
    interface Input extends Recording.Source {
        // read must be nonblocking. A zero result means no samples are ready yet.
        void release();

        // Called by the writer outside the capture lock. Only inspect system
        // audio state here, as pause can release the input concurrently.
        default Recording.End interruption() { return null; }
    }

    final Recording take = new Recording();
    private Input source;
    private long lastSamples;
    private static final int QUIET_SAMPLES = 4 * 16000;
    private int trailingZeros;
    private final List<Integer> markers = new ArrayList<>();

    synchronized int mark() {
        int at = take.elapsedMs();
        if (!take.active() || paused() || at == 0) return -1;
        if (!markers.isEmpty() && at - markers.get(markers.size() - 1) < 500) return -1;
        markers.add(at);
        return at;
    }

    synchronized List<Integer> markers() { return new ArrayList<>(markers); }

    synchronized void attach(Input input) {
        if (!take.active() || source != null) throw new IllegalStateException();
        source = input;
        lastSamples = System.nanoTime();
        notifyAll();
    }

    synchronized boolean paused() { return source == null && take.active(); }

    synchronized boolean noSound() { return trailingZeros >= QUIET_SAMPLES; }

    // Only count consecutive, exactly zero PCM16 samples from this input.
    // A quiet microphone is advisory. It never changes what the writer saves.
    private void measureSilence(byte[] pcm, int offset, int count) {
        int end = offset + count;
        int start = end;
        while (start > offset && pcm[start - 1] == 0 && pcm[start - 2] == 0) start -= 2;
        int prior = start == offset ? trailingZeros : 0;
        trailingZeros = Math.min(QUIET_SAMPLES, prior + (end - start) / 2);
    }

    synchronized void pause() {
        trailingZeros = 0;
        Input old = source;
        source = null;
        if (old != null) old.release();
    }

    synchronized void silenced(Input input) {
        if (input == source) stop(Recording.End.SILENCED);
    }

    synchronized void stop(Recording.End reason) {
        take.stop(reason);
        pause();
        notifyAll();
    }

    @Override public int read(byte[] samples, int offset, int length) {
        while (true) {
            Input input;
            int count;
            synchronized (this) {
                if (!take.active()) return 0;
                input = source;
                try {
                    if (input == null) {
                        wait();
                        continue;
                    }
                    count = input.read(samples, offset, length);
                    long now = System.nanoTime();
                    if (count != 0) lastSamples = now;
                    else {
                        // A disconnected input can stall without a read error.
                        // Quiet PCM still returns bytes and resets this clock.
                        long idle = now - lastSamples;
                        if (idle >= 3_000_000_000L) return -1;
                        wait(40);
                        if (idle < 40_000_000L || source != input) continue;
                    }
                } catch (InterruptedException interrupted) {
                    Thread.currentThread().interrupt();
                    return -1;
                }
            }

            // Verify each block before handing it to the WAV writer. A pause
            // or silencing callback can detach the source during this query.
            Recording.End reason = input.interruption();
            synchronized (this) {
                if (source != input) continue;
                if (reason != null) {
                    stop(reason);
                    return 0;
                }
                if (count > 0 && count <= length && count % 2 == 0) measureSilence(samples, offset, count);
                if (count != 0) return count;
            }
        }
    }

    File save(File folder) throws IOException {
        try {
            return take.capture(folder, this);
        } finally {
            stop(Recording.End.MICROPHONE);
        }
    }
}
