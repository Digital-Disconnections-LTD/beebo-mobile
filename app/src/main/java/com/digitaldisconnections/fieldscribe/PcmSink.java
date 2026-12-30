package com.digitaldisconnections.fieldscribe;

import java.io.File;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** Streaming downmix and sample-rate conversion into the notebook's existing WAV format. */
final class PcmSink implements AutoCloseable {
    // Distinguish a retryable local write failure from an unreadable input.
    static final class WriteFailure extends IOException {
        WriteFailure() { super("Cannot save audio"); }
        WriteFailure(IOException cause) { super(cause); }
    }

    private final RandomAccessFile out;
    private final File file;
    private final ByteBuffer block = ByteBuffer.allocate(32768).order(ByteOrder.LITTLE_ENDIAN);
    private int rate, channels, phase, bytes, nextCheck;
    private long sum;
    private short[] interleaved;
    private final long[] channelEnergy = new long[8];
    private int buffered;

    PcmSink(File file) throws IOException {
        this.file = file;
        try {
            out = new RandomAccessFile(file, "rw");
            try {
                out.setLength(0);
                out.write(Wave.header(0));
            } catch (IOException failure) {
                out.close();
                throw failure;
            }
        } catch (IOException failure) {
            throw new WriteFailure(failure);
        }
    }

    void format(int hz, int channelCount) throws IOException {
        if (hz < 8000 || hz > 192000 || channelCount < 1 || channelCount > 8)
            throw new IOException("Unsupported PCM format");
        if (rate != 0 && (hz != rate || channelCount != channels))
            throw new IOException("Audio format changed");
        if (rate == 0 && channelCount > 1)
            interleaved = new short[(hz / 32) * channelCount];
        rate = hz;
        channels = channelCount;
    }

    void append(ByteBuffer pcm) throws IOException {
        if (rate == 0 || pcm.remaining() % (2 * channels) != 0)
            throw new IOException("Incomplete audio frame");
        pcm.order(ByteOrder.LITTLE_ENDIAN);
        while (pcm.hasRemaining()) {
            if (channels == 1) resample(pcm.getShort());
            else {
                for (int c = 0; c < channels; c++) interleaved[buffered++] = pcm.getShort();
                if (buffered == interleaved.length) downmix();
            }
        }
    }

    // Decide over ~31 ms of input, independent of MediaCodec's buffer sizes.
    // If averaging loses at least 12 dB relative to the strongest channel,
    // retain one original channel. Prefer the first when channels are close
    // so small gain differences don't keep inverting a near-antiphase signal.
    private void downmix() throws IOException {
        if (buffered == 0) return;
        java.util.Arrays.fill(channelEnergy, 0);
        long mixedEnergy = 0;
        for (int i = 0; i < buffered; i += channels) {
            int total = 0;
            for (int c = 0; c < channels; c++) {
                int value = interleaved[i + c];
                channelEnergy[c] += value * value;
                total += value;
            }
            mixedEnergy += (long) total * total;
        }
        int loudest = 0;
        for (int c = 1; c < channels; c++)
            if (channelEnergy[c] > channelEnergy[loudest]) loudest = c;
        boolean suppressed = 16 * mixedEnergy < channelEnergy[loudest] * channels * channels;
        int selected = 2 * channelEnergy[0] >= channelEnergy[loudest] ? 0 : loudest;
        for (int i = 0; i < buffered; i += channels) {
            if (suppressed) resample(interleaved[i + selected]);
            else {
                int total = 0;
                for (int c = 0; c < channels; c++) total += interleaved[i + c];
                resample(total / channels);
            }
        }
        buffered = 0;
    }

    private void resample(int sample) throws IOException {
        // Integrate over each 16 kHz interval across fractional input frames.
        int remaining = 16000;
        while (remaining > 0) {
            int span = Math.min(remaining, rate - phase);
            sum += (long) sample * span;
            remaining -= span;
            phase += span;
            if (phase == rate) {
                if (bytes == Wave.MAX) throw new IOException("Over two hours");
                block.putShort((short) (sum / rate));
                bytes += 2;
                if (!block.hasRemaining()) flush();
                phase = 0;
                sum = 0;
            }
        }
    }

    private void flush() throws IOException {
        if (bytes >= nextCheck) {
            if (file.getParentFile().getUsableSpace() < 8 * 1024 * 1024)
                throw new WriteFailure();
            nextCheck = bytes + 1024 * 1024;
        }
        try { out.write(block.array(), 0, block.position()); }
        catch (IOException failure) { throw new WriteFailure(failure); }
        block.clear();
    }

    int durationMs() { return bytes / 32; }

    void finish(long declaredMs) throws IOException {
        downmix();
        if (bytes == 0 || (bytes == Wave.MAX && phase != 0)) throw new IOException("Invalid duration");
        // Allow encoder padding and approximate MP3 duration estimates. Do not
        // commit just the beginning of a damaged or truncated long file.
        if (declaredMs > 0 && declaredMs - durationMs() > Math.max(500, declaredMs / 20))
            throw new IOException("Incomplete audio");
        flush();
        try {
            out.seek(0);
            out.write(Wave.header(bytes));
            out.getFD().sync();
        } catch (IOException failure) {
            throw new WriteFailure(failure);
        }
    }

    @Override public void close() throws IOException {
        try { out.close(); }
        catch (IOException failure) { throw new WriteFailure(failure); }
    }
}
