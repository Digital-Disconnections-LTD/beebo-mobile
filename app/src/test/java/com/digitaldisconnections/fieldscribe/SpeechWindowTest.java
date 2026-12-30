package com.digitaldisconnections.fieldscribe;

import java.io.ByteArrayInputStream;
import java.io.DataInputStream;
import java.io.EOFException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Random;
import org.junit.Test;
import static org.junit.Assert.*;

public class SpeechWindowTest {
    private static DataInputStream input(byte[] data) {
        return new DataInputStream(new ByteArrayInputStream(data));
    }

    @Test public void irregularLengthsConsumeEverySampleExactlyOnce() throws Exception {
        Random random = new Random(17);
        for (int length : new int[]{1, 80, 192000, 192001, 192500, 193281, 210001, 990137}) {
            byte[] audio = new byte[length * 2];
            random.nextBytes(audio);
            ByteBuffer expected = ByteBuffer.wrap(audio).order(ByteOrder.LITTLE_ENDIAN);
            SpeechWindow window = new SpeechWindow();
            DataInputStream source = input(audio);
            int at = 0;
            while (at < length) {
                int count = window.read(source, length - at, 1);
                assertTrue(count > 0 && count <= 192000);
                if (count < length - at) {
                    assertEquals(0, count % 320);
                    assertTrue(length - at - count >= 16000);
                    assertTrue(count >= 136000);
                }
                for (int i = 0; i < count; i++) assertEquals(expected.getShort() / 32768f, window.samples()[i], 0f);
                at += count;
                window.advance(count);
            }
            assertEquals(0, source.available());
            assertFalse(expected.hasRemaining());
        }
    }

    @Test public void silenceNearTheLimitWinsAndLookaheadIsAmplifiedOnlyOnce() throws Exception {
        int length = 14 * 16000;
        byte[] data = new byte[length * 2];
        for (int i = 0; i < length; i++) if (Math.abs(i - 160000) >= 1281) data[2 * i] = 99;
        DataInputStream source = input(data);
        SpeechWindow window = new SpeechWindow();
        int count = window.read(source, length, 16);
        assertEquals(160000, count);
        window.observe(new Transcript.Builder(14000), count, 16);
        window.advance(count);
        int tail = window.read(source, length - count, 16);
        assertEquals(64000, tail);
        assertEquals(0, window.samples()[1280], 0);
        assertEquals(99 * 16 / 32768f, window.samples()[1281], 0);
        assertEquals(window.samples()[1281], window.samples()[tail - 1], 0);
    }

    @Test public void digitalSilenceAfterSpeechAndUnexpectedEndOfInput() throws Exception {
        byte[] pcm = new byte[13 * 32000];
        pcm[0] = 1;
        SpeechWindow window = new SpeechWindow();
        DataInputStream stream = input(pcm);
        int count = window.read(stream, pcm.length / 2, 1);
        assertTrue(window.audible(count));
        window.advance(count);
        count = window.read(stream, pcm.length / 2 - count, 1);
        assertFalse(window.audible(count));
        assertThrows(EOFException.class, () -> new SpeechWindow().read(input(new byte[19]), 10, 1));
    }

    @Test public void wordTimesStayInsideWindowsWhenPiecesAreAdjacent() {
        Transcript.Builder builder = new Transcript.Builder(1500);
        TimedWords first = new TimedWords(builder, 0, 400);
        first.accept(" hello", 0);
        first.accept(" ", 80);
        first.accept("w", 120);
        first.accept("orld", 360);
        first.finish();
        TimedWords last = new TimedWords(builder, 400, 1100);
        last.accept(" one", 1000);
        last.finish();
        Transcript result = builder.build();
        assertEquals("hello world\none", result.text());
        assertEquals(400, result.cues.get(0).end);
        assertEquals(1400, result.cues.get(1).start);
        assertEquals(1500, result.cues.get(1).end);
    }

    @Test public void spectrumHandlesReflectionAndConstantInputWithoutNonFiniteValues() {
        MelFeatures features = new MelFeatures();
        assertEquals(0, features.extract(new float[1], 1).length);
        for (int length : new int[]{80, 160, 400, 16000}) {
            float[] pcm = new float[length];
            for (float f : features.extract(pcm, length)) assertEquals(0, f, 0);
            pcm[0] = -1f;
            pcm[length - 1] = 1f;
            float[] values = features.extract(pcm, length);
            assertEquals((length + 80) / 160 * 80, values.length);
            for (float f : values) assertTrue(Float.isFinite(f));
        }
    }
}
