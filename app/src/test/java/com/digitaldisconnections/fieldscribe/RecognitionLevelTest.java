package com.digitaldisconnections.fieldscribe;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.util.concurrent.CancellationException;

import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

import static org.junit.Assert.*;

public class RecognitionLevelTest {
    @Rule public TemporaryFolder directory = new TemporaryFolder();

    private File clip(int peak) throws IOException {
        File file = directory.newFile();
        ByteBuffer data = ByteBuffer.allocate(320000).order(ByteOrder.LITTLE_ENDIAN);
        data.putShort((short) (peak / 2));
        data.putShort(data.capacity() - 2, (short) -peak);
        try (FileOutputStream out = new FileOutputStream(file)) {
            out.write(Wave.header(data.capacity()));
            out.write(data.array());
        }
        return file;
    }

    @Test public void quietInputIsBoundedAndOriginalPcmNeverChanges() throws Exception {
        for (int peak : new int[]{0, 1, 80, 700, 1450, 4095, 4096, 30000, 32768}) {
            File file = clip(peak);
            byte[] original = Files.readAllBytes(file.toPath());
            double level = RecognitionLevel.measure(file, (s, p) -> assertTrue(p >= 0 && p <= 100));
            if (peak == 0) assertEquals(0.0, level, 0);
            if (peak >= 4096) assertEquals(1.0, level, 0);
            if (peak > 0 && peak <= 4095) assertTrue(level > 1 && level <= 16);
            byte[] last = new byte[]{original[original.length - 2], original[original.length - 1]};
            RecognitionLevel.apply(last, last.length, level);
            short actual = ByteBuffer.wrap(last).order(ByteOrder.LITTLE_ENDIAN).getShort();
            assertEquals(peak > 4095 ? -peak : -Math.min(23000, peak * 16), actual);
            assertArrayEquals(original, Files.readAllBytes(file.toPath()));
        }
    }

    @Test public void canceledPreflightStopsBeforeRecognition() throws Exception {
        assertThrows(CancellationException.class, () -> RecognitionLevel.measure(clip(100), (s, p) -> {
            if (p > 0) throw new CancellationException();
        }));
    }
}
