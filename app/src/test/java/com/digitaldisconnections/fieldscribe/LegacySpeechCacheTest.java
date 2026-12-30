package com.digitaldisconnections.fieldscribe;

import java.nio.file.Files;
import java.nio.file.Path;
import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;
import static org.junit.Assert.*;

public class LegacySpeechCacheTest {
    @Rule public TemporaryFolder temp = new TemporaryFolder();

    @Test public void mixedCacheLeavesNeighborsRecordingsChangedFilesAndLinksIntact() throws Exception {
        Path root = temp.getRoot().toPath();
        Path noBackup = Files.createDirectory(root.resolve("no_backup"));
        Path model = Files.createDirectory(noBackup.resolve("vosk-model-small-en-us-0.15"));
        Path ready = Files.createFile(model.resolve(".ready"));
        Path neighbor = Files.createFile(noBackup.resolve(".ready"));
        Path rec = Files.createDirectories(root.resolve("files/recordings"));
        Path audio = Files.write(rec.resolve("take.wav"), Wave.header(0));
        Path conf = Files.createDirectory(model.resolve("conf"));
        Path changed = Files.write(conf.resolve("model.conf"), new byte[290]); // Right size, wrong content.
        Path unexpected = Files.createFile(conf.resolve("keep.txt"));
        Path nested = Files.createDirectories(model.resolve("graph/phones/another"));
        Path nestedReady = Files.createFile(nested.resolve(".ready"));
        Path link = Files.createSymbolicLink(model.resolve("am"), rec);
        Path symlink = Files.createSymbolicLink(model.resolve("README"), audio);
        LegacySpeechCache.remove(noBackup.toFile());
        LegacySpeechCache.remove(noBackup.toFile());
        assertFalse(Files.exists(ready));
        for (Path kept : new Path[]{neighbor, audio, changed, unexpected, nestedReady, link, symlink})
            assertTrue(kept.toString(), Files.exists(kept));
        assertArrayEquals(Wave.header(0), Files.readAllBytes(audio));
        assertArrayEquals(new byte[290], Files.readAllBytes(changed));
    }

    @Test public void neverFollowAnAliasInPlaceOfTheOldCache() throws Exception {
        Path root = temp.getRoot().toPath();
        Path target = Files.createDirectory(root.resolve("other"));
        Path ready = Files.createFile(target.resolve(".ready"));
        Files.createSymbolicLink(root.resolve("vosk-model-small-en-us-0.15"), target);
        LegacySpeechCache.remove(root.toFile());
        assertTrue(Files.exists(ready));
    }
}
