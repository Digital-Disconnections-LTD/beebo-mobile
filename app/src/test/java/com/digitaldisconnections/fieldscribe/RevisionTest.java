package com.digitaldisconnections.fieldscribe;

import java.util.Arrays;
import java.io.*;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import org.junit.Test;
import org.junit.Rule;
import org.junit.rules.TemporaryFolder;
import static org.junit.Assert.*;

public class RevisionTest {
    @Rule public TemporaryFolder directory = new TemporaryFolder();

    @Test public void antiphaseIsPreservedWithoutDiscardingDistinctChannels() throws Exception {
        for (int mode = 0; mode <= 5; mode++) {
            File f = directory.newFile();
            int n = 16011;
            short[] expected = new short[n];
            try (PcmSink sink = new PcmSink(f)) {
                sink.format(16000, 2);
                for (int first = 0; first < n; first += 113) {
                    ByteBuffer bytes = ByteBuffer.allocate(Math.min(113,n-first)*4).order(ByteOrder.LITTLE_ENDIAN);
                    for (int i = first; bytes.hasRemaining(); i++) {
                        short a = (short) (18000 * Math.sin(i * .19));
                        short b = (short) (15000 * Math.cos(i * .44));
                        short left = mode == 3 ? 0 : a;
                        short right = mode == 0 ? a : mode == 1 ? (short) -a : mode == 2 ? 0
                            : mode == 3 ? a : mode == 4 ? b : (short) (-a*.92);
                        expected[i] = mode == 1 || mode == 5 ? a : (short) ((left + right) / 2);
                        bytes.putShort(left).putShort(right);
                    }
                    bytes.flip();
                    sink.append(bytes);
                }
                sink.finish(1000);
            }
            try (DataInputStream input = new DataInputStream(new BufferedInputStream(new FileInputStream(f)))) {
                assertEquals(n*2, Wave.locate(input));
                for (short value : expected) assertEquals(value, Short.reverseBytes(input.readShort()));
            }
        }
    }

    @Test public void normalizedMatchesReferToOriginalOffsetsAndFirstVisibleCue() {
        Transcript sheet = new Transcript(Arrays.asList(
            new Transcript.Cue(20,500,"alpha",null), new Transcript.Cue(700,980,"um",null),
            new Transcript.Cue(1100,1800,"delta","beta\tgamma"), new Transcript.Cue(2100,2500,"later",null)),true);
        NoteSearch.Hit hit = new NoteSearch("  ALPHA. \n beta   gamma  ").cues(sheet);
        assertNotNull(hit);
        assertEquals(0,hit.start);
        assertEquals(3,hit.end);
        assertEquals(2,sheet.firstMatch("beta gamma"));
        assertEquals(3,sheet.firstMatch("Later"));
        assertEquals(-1,sheet.firstMatch("beta delta"));
        assertEquals(-1,sheet.firstMatch(".*"));
        String longText = "a ".repeat(249980) + "INDEX \n  (beta)";
        NoteSearch.Hit end = new NoteSearch("index (beta)").find(longText);
        assertEquals("INDEX \n  (beta)",longText.substring(end.start,end.end));
    }

    @Test public void ordinarySubRipPunctuationAndControlSequences() {
        Transcript sheet = new Transcript(Arrays.asList(new Transcript.Cue(20,500,
            "Math 1 < 2 & 3 > 2",null), new Transcript.Cue(500,1500,
            "<i>tag</i> {\\an7} \\N",null)),false);
        assertTrue(sheet.subtitle(false).contains("Math 1 < 2 & 3 > 2"));
        assertTrue(sheet.subtitle(false).contains("<\u2060i>tag<\u2060/i> {\u2060\\an7} \\\u2060N"));
        assertTrue(sheet.subtitle(true).contains("Math 1 &lt; 2 &amp; 3 &gt; 2"));
    }

    @Test public void exactWaveformRetainsTransientNearEndOfTwoHourFile() throws Exception {
        // Generate sparse samples as blocks to avoid allocating 230 MB.
        InputStream sparse = new InputStream() {
            private int remaining = Wave.MAX;
            @Override public int read() { throw new AssertionError(); }
            @Override public int read(byte[] b, int off, int len) {
                if (remaining == 0) return -1;
                int size = Math.min(remaining, len);
                Arrays.fill(b, off, off + size, (byte) 0);
                if (remaining == Wave.MAX) b[off + 1] = 32;
                remaining -= size;
                if (remaining == 0) b[off + size - 1] = (byte) 128;
                return size;
            }
        };
        try (DataInputStream in = new DataInputStream(new SequenceInputStream(
                new ByteArrayInputStream(Wave.header(Wave.MAX)), sparse))) {
            PeakEnvelope waveform = new PeakEnvelope(in, 68);
            assertEquals(7200000, waveform.durationMs);
            assertEquals(.5f, waveform.levels[0], .001f);
            assertEquals(1f, waveform.levels[67], .001f);
            for (int i = 1; i < 67; i++) assertEquals(0f, waveform.levels[i], 0f);
        }
    }

    @Test public void audioTitlesCannotIntroducePathsOrDoubleExtensions() {
        assertEquals("Renamed.wav", Exports.audioName("Renamed.mp3"));
        assertEquals("A_B_C.wav", Exports.audioName("A/B:C"));
        assertEquals("Recording.wav", Exports.audioName("..."));
    }
}
