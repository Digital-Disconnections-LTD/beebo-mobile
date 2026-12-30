package com.digitaldisconnections.fieldscribe;

import java.io.*;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;
import static org.junit.Assert.*;

public class PcmSinkTest {
    @Rule public TemporaryFolder directory = new TemporaryFolder();

    @Test public void oneSecondStereoDownmixIsExactAtArbitraryBufferBoundaries() throws Exception {
        for (int rate : new int[]{8000, 16000, 22050, 44100, 48000, 96000}) {
            File wav = directory.newFile();
            try (PcmSink sink = new PcmSink(wav)) {
                sink.format(rate, 2);
                for (int frame = 0; frame < rate; frame += 119) {
                    ByteBuffer block = ByteBuffer.allocate(Math.min(119, rate - frame) * 4).order(ByteOrder.LITTLE_ENDIAN);
                    while (block.hasRemaining()) block.putShort((short) -1234).putShort((short) 3234);
                    block.flip();
                    sink.append(block);
                }
                sink.finish(1000);
            }
            Wave.checkContainer(wav);
            assertEquals(32044, wav.length());
            try (DataInputStream in = new DataInputStream(new FileInputStream(wav))) {
                assertEquals(32000, Wave.locate(in));
                for (int i = 0; i < 16000; i++) assertEquals(1000, Short.reverseBytes(in.readShort()));
            }
        }
    }

    @Test public void invalidOrIncompleteInputNeverCommitsAnAudioHeader() throws Exception {
        File wav = directory.newFile();
        try (PcmSink sink = new PcmSink(wav)) {
            assertThrows(IOException.class, () -> sink.format(0, 1));
            assertThrows(IOException.class, () -> sink.format(16000, 99));
            sink.format(16000, 1);
            assertThrows(IOException.class, () -> sink.finish(0));
            assertThrows(IOException.class, () -> sink.append(ByteBuffer.allocate(5)));
            assertThrows(IOException.class, () -> sink.format(32000, 1));
            sink.append(ByteBuffer.allocate(1024));
            assertThrows(IOException.class, () -> sink.finish(60000));
        }
        assertArrayEquals(Wave.header(0), Files.readAllBytes(wav.toPath()));
    }

    @Test public void brokenRiffAndIsoContainersRejectedBeforeDecoding() throws Exception {
        File wav = directory.newFile();
        Files.write(wav.toPath(), Wave.header(32000));
        assertThrows(IOException.class, () -> Wave.checkContainer(wav));
        File iso = directory.newFile();
        Files.write(iso.toPath(), ByteBuffer.allocate(16).putInt(4096).putInt(0x66747970).array());
        assertThrows(IOException.class, () -> Wave.checkContainer(iso));
    }
}
