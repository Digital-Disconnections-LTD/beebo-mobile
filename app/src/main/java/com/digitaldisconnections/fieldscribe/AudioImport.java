package com.digitaldisconnections.fieldscribe;

import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.media.AudioFormat;
import android.media.MediaCodec;
import android.media.MediaCodecInfo.CodecProfileLevel;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.net.Uri;
import android.os.CancellationSignal;
import android.os.SystemClock;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Base64;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;

/** Never give the selected URI to a decoder. Work on a private, bounded, seekable copy. */
final class AudioImport {
    private static final long LIMIT = 512L * 1024 * 1024;
    private static final int MAX_MS = Wave.MAX / 32;
    // Allow for timestamp rounding and two 72 ms packets at the lowest MP3 sample rate.
    private static final int END_TOLERANCE_MS = 150;

    static final class InvalidInput extends IOException { }
    static final class ChangedSource extends IOException { }

    static void read(Context app, Uri uri, CancellationSignal signal, File target, Progress job)
            throws IOException {
        read(app, uri, signal, target, job, null);
    }

    static void read(Context app, Uri uri, CancellationSignal signal, File target, Progress job,
                     String expected) throws IOException {
        File source;
        try { source = File.createTempFile("beebo-", ".source", app.getCacheDir()); }
        catch (IOException failure) { throw new PcmSink.WriteFailure(failure); }
        try {
            if (uri == null) {
                try (InputStream in = app.getAssets().open("Garden.wav")) {
                    copy(in, -1, source, job);
                }
            } else {
                // The decoder only receives the exact private copy that
                // passed verification. Never check then reopen the provider.
                try {
                    String actual = transfer(app, uri, signal, source, job);
                    if (expected != null && !expected.equals(actual)) throw new ChangedSource();
                } catch (InvalidInput invalid) {
                    if (expected != null) throw new ChangedSource();
                    throw invalid;
                }
            }
            signal.throwIfCanceled();
            decode(source, target, job);
        } finally {
            source.delete();
        }
    }

    static String fingerprint(Context app, Uri uri, CancellationSignal signal, Progress job)
            throws IOException {
        return transfer(app, uri, signal, null, job);
    }

    private static String transfer(Context app, Uri uri, CancellationSignal signal, File destination,
                                   Progress job) throws IOException {
        if (!"content".equals(uri.getScheme())) throw new InvalidInput();
        try (AssetFileDescriptor fd = app.getContentResolver().openAssetFileDescriptor(uri, "r", signal)) {
            if (fd == null) throw new FileNotFoundException();
            try (InputStream in = fd.createInputStream()) {
                // Providers may return a pipe. Closing it also interrupts a
                // blocked read when a user cancels either pass.
                signal.setOnCancelListener(() -> {
                    try { in.close(); } catch (IOException ignored) { }
                });
                try {
                    signal.throwIfCanceled();
                    return copy(in, fd.getLength(), destination, job);
                } finally {
                    signal.setOnCancelListener(null);
                }
            }
        } catch (InvalidInput | PcmSink.WriteFailure failure) {
            throw failure;
        } catch (IOException | IllegalArgumentException unavailable) {
            signal.throwIfCanceled();
            throw new FileNotFoundException("Cannot read selected document");
        }
    }

    private static FileOutputStream destination(File file) throws PcmSink.WriteFailure {
        if (file == null) return null;
        try { return new FileOutputStream(file); }
        catch (IOException failure) { throw new PcmSink.WriteFailure(failure); }
    }

    // The first pass reads only a 64 KiB window. A second pass hashes the
    // bytes as they are written, before any WAV or journal entry can publish.
    static String copy(InputStream input, long length, File file, Progress job) throws IOException {
        if (length > LIMIT || length == 0) throw new InvalidInput();
        long available = file == null ? LIMIT : file.getParentFile().getUsableSpace() - 16L * 1024 * 1024;
        if (length > available) throw new PcmSink.WriteFailure();
        MessageDigest digest;
        try { digest = MessageDigest.getInstance("SHA-256"); }
        catch (NoSuchAlgorithmException missing) { throw new AssertionError(missing); }
        String stage = file == null ? "Checking file" : "Importing audio";
        job.update(stage, length > 0 ? 0 : -1);
        try (FileOutputStream out = destination(file)) {
            byte[] buffer = new byte[65536];
            long total = 0;
            while (true) {
                int n;
                try { n = input.read(buffer); }
                catch (IOException unreadable) { throw new FileNotFoundException("Cannot read selected audio"); }
                if (n == -1) break;
                total += n;
                if (n == 0 || total > LIMIT || (length > 0 && total > length)) throw new InvalidInput();
                if (total > available) throw new PcmSink.WriteFailure();
                digest.update(buffer, 0, n);
                if (out != null) out.write(buffer, 0, n);
                job.update(stage, length > 0 ? (int) (100 * total / length) : -1);
            }
            if (total == 0 || (length > 0 && total != length)) throw new InvalidInput();
            return Base64.getEncoder().encodeToString(digest.digest());
        } catch (InvalidInput | PcmSink.WriteFailure | FileNotFoundException failure) {
            throw failure;
        } catch (IOException failure) {
            throw new PcmSink.WriteFailure(failure);
        }
    }

    static void decode(File source, File target, Progress job) throws IOException {
        job.update("Preparing audio", 0);
        Wave.checkContainer(source);
        MediaExtractor extractor = new MediaExtractor();
        try (FileInputStream input = new FileInputStream(source);
             PcmSink output = new PcmSink(target)) {
            extractor.setDataSource(input.getFD());
            for (int i = 0; i < extractor.getTrackCount(); i++) {
                MediaFormat format = extractor.getTrackFormat(i);
                String type = format.getString(MediaFormat.KEY_MIME);
                if (type == null || !type.startsWith("audio/")) continue;
                long ms = format.getLong(MediaFormat.KEY_DURATION, -1L) / 1000;
                long unindexedBytes = "audio/mpeg".equals(type) ? unindexedMp3Bytes(source, format) : -1;
                // PcmSink also enforces the two-hour cap on actual decoded samples.
                if (unindexedBytes < 0 && ms > MAX_MS + 500) throw new IOException("Over two hours");
                extractor.selectTrack(i);
                if ("audio/raw".equals(type)) {
                    configure(output, format);
                    ByteBuffer data = ByteBuffer.allocateDirect(1024 * 1024);
                    for (;;) {
                        data.clear();
                        int n = extractor.readSampleData(data, 0);
                        if (n < 0) break;
                        if (n == 0 || n > data.capacity()) throw new IOException();
                        data.position(0);
                        data.limit(n);
                        output.append(data);
                        progress(job, output, ms);
                        if (!extractor.advance()) break;
                    }
                } else {
                    ms = unpack(extractor, format, type, output, ms, unindexedBytes, job);
                }
                // Some extractors expose FLAC as PCM. Both report the original sample count.
                if (("audio/raw".equals(type) || "audio/flac".equals(type))
                        && ms > output.durationMs() + END_TOLERANCE_MS) throw new IOException("Incomplete audio");
                output.finish(ms);
                return;
            }
            throw new IOException("No audio track");
        } finally {
            extractor.release();
        }
    }

    // Without an index Android can estimate MP3 duration from just the first
    // frame's bitrate. Only override it when the estimate exactly describes
    // the file after its leading ID3 tag. Require every audio byte below.
    private static long unindexedMp3Bytes(File source, MediaFormat format) throws IOException {
        if (format.containsKey(MediaFormat.KEY_ENCODER_DELAY)
                || format.containsKey(MediaFormat.KEY_ENCODER_PADDING)) return -1;
        int bitrate = format.getInteger(MediaFormat.KEY_BIT_RATE, 0);
        if (bitrate <= 0) return -1;
        try (RandomAccessFile in = new RandomAccessFile(source, "r")) {
            long start = 0;
            if ((in.readInt() >>> 8) == 0x494433) { // ID3v2 synchsafe size
                in.seek(6);
                for (int i = 0; i < 4; i++) {
                    int b = in.readUnsignedByte();
                    if (b > 127) return -1;
                    start = start * 128 + b;
                }
                start += 10;
            }
            long end = in.length();
            if (start + 2 > end || (end - start) * 8_000_000L / bitrate
                    != format.getLong(MediaFormat.KEY_DURATION, -1L)) return -1;
            in.seek(start);
            if ((in.readUnsignedShort() & 0xffe6) != 0xffe2) return -1; // MPEG layer III
            if (end - start >= 128) {
                in.seek(end - 128);
                if ((in.readInt() >>> 8) == 0x544147) end -= 128; // ID3v1
            }
            if (end - start >= 32) {
                in.seek(end - 32);
                if (in.readLong() == 0x4150455441474558L) return -1; // APE tag
            }
            return end - start;
        }
    }

    private static void configure(PcmSink output, MediaFormat format) throws IOException {
        if (format.getInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
            != AudioFormat.ENCODING_PCM_16BIT) throw new IOException("Unsupported decoder output");
        output.format(format.getInteger(MediaFormat.KEY_SAMPLE_RATE), format.getInteger(MediaFormat.KEY_CHANNEL_COUNT));
    }

    private static void progress(Progress job, PcmSink output, long ms) {
        job.update("Preparing audio", ms > 0 ? (int) Math.min(99, output.durationMs() * 100L / ms) : -1);
    }

    private static boolean allZero(ByteBuffer packet, int size) {
        for (int i = 0; i < size; i++) if (packet.get(i) != 0) return false;
        return true;
    }

    private static long unpack(MediaExtractor input, MediaFormat format, String type, PcmSink output,
                               long ms, long unindexedBytes, Progress job) throws IOException {
        int profile = MediaFormat.MIMETYPE_AUDIO_AAC.equals(type)
            ? format.getInteger(MediaFormat.KEY_AAC_PROFILE, -1) : -1;
        boolean checkAac = profile == CodecProfileLevel.AACObjectLC || profile == CodecProfileLevel.AACObjectHE
            || profile == CodecProfileLevel.AACObjectHE_PS;
        int zeroRun = 0;
        MediaCodec decoder = MediaCodec.createDecoderByType(type);
        try {
            format.setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT);
            decoder.configure(format, null, null, 0);
            decoder.start();
            boolean exhausted = false;
            long consumed = 0, lastPacketMs = -1;
            MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            long lastOutput = SystemClock.elapsedRealtime();
            for (;;) {
                if (unindexedBytes > 0) job.update("Preparing audio", (int) Math.min(99, consumed * 100 / unindexedBytes));
                else progress(job, output, ms);
                if (SystemClock.elapsedRealtime() - lastOutput > 15000) throw new IOException("Decoder stalled");
                if (!exhausted) {
                    int slot = decoder.dequeueInputBuffer(5000);
                    if (slot >= 0) {
                        ByteBuffer data = decoder.getInputBuffer(slot);
                        if (data == null || input.getSampleSize() > data.capacity()) throw new IOException();
                        int size = input.readSampleData(data, 0);
                        if (size < 0) {
                            exhausted = true;
                            decoder.queueInputBuffer(slot, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                        } else {
                            if (size == 0 || (input.getSampleFlags() & MediaExtractor.SAMPLE_FLAG_ENCRYPTED) != 0)
                                throw new IOException();
                            // The decoder can conceal erased AAC packets with silence.
                            // Encoded silence still has nonzero syntax in these profiles.
                            // Examine complete compressed packets only, never PCM.
                            if (checkAac) {
                                zeroRun = allZero(data, size) ? zeroRun + 1 : 0;
                                if (zeroRun >= 3) throw new IOException("Damaged AAC audio");
                            }
                            consumed += size;
                            long packetUs = input.getSampleTime();
                            lastPacketMs = packetUs / 1000;
                            decoder.queueInputBuffer(slot, 0, size, packetUs, 0);
                            input.advance();
                        }
                    }
                }
                int slot = decoder.dequeueOutputBuffer(info, 5000);
                if (slot == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    configure(output, decoder.getOutputFormat());
                } else if (slot >= 0) {
                    try {
                        if (info.size > 0 && (info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
                            ByteBuffer pcm = decoder.getOutputBuffer(slot);
                            if (pcm == null) throw new IOException();
                            pcm.position(info.offset);
                            pcm.limit(info.offset + info.size);
                            output.append(pcm);
                            lastOutput = SystemClock.elapsedRealtime();
                        }
                    } finally {
                        decoder.releaseOutputBuffer(slot, false);
                    }
                    if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) break;
                }
            }
            if (unindexedBytes > 0) {
                if (consumed != unindexedBytes) throw new IOException("Incomplete audio");
                return lastPacketMs;
            }
            // Indexed MP3 duration includes encoder delay and padding. Compare
            // the last packet timestamp before trimming either from the PCM.
            if ("audio/mpeg".equals(type) && format.containsKey(MediaFormat.KEY_ENCODER_PADDING)
                    && lastPacketMs >= 0 && ms > lastPacketMs + END_TOLERANCE_MS)
                throw new IOException("Incomplete audio");
            return ms;
        } finally {
            decoder.release();
        }
    }
}
