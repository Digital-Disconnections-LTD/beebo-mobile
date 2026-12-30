package com.digitaldisconnections.fieldscribe;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;

import static java.nio.file.LinkOption.NOFOLLOW_LINKS;

/** Reclaim the old extracted model only after the replacement has loaded.
 * All names, lengths and digests come from the prior app's English archive.
 * Leave changed files and unfamiliar contents untouched. Never recurse.
 */
final class LegacySpeechCache {
    private static final String DIRECTORY = "vosk-model-small-en-us-0.15";

    static void remove(File noBackup) {
        Path folder = noBackup.toPath().resolve(DIRECTORY);
        if (!Files.isDirectory(folder, NOFOLLOW_LINKS)) return;
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            byte[] buffer = new byte[65536];
            removeFile(folder, "am/final.mdl", 15962575,
                "75370a0137f9daf8f469dedd7daa4513ae7a621f03240c6e512e2b50b656a7b6", digest, buffer);
            removeFile(folder, "graph/disambig_tid.int", 102,
                "9ad87cc166d0998f08f758f47a6223a120dfffcbee805c4849c3aa5e6bb3c0fc", digest, buffer);
            removeFile(folder, "graph/HCLr.fst", 22416994,
                "5caafba3081e1646545ac6bff0dd7a318e53dcbdc86f237909ce1d2ac1293d34", digest, buffer);
            removeFile(folder, "graph/Gr.fst", 24013795,
                "023c8b7e30704a9e37765c635c252e608a02f361235bf94abdcf2a5225d85b20", digest, buffer);
            removeFile(folder, "graph/phones/word_boundary.int", 1761,
                "da199d9c991e0e84681ddbb34627b915b26302d50a8fdaa23c51e2bc3a50b5c3", digest, buffer);
            removeFile(folder, "conf/model.conf", 290,
                "8f14cb1eeb07c762c371db648c6be688d347236155ca0f64fb13b6567a8ce81f", digest, buffer);
            removeFile(folder, "conf/mfcc.conf", 131,
                "1e2228006d01d805ad1c267fee9f79709ca87ac51bd82b0e3f5c69ba543f0fc4", digest, buffer);
            removeFile(folder, "ivector/splice.conf", 35,
                "9f0c5f7c82d18eaf25d8bce470efa9f7741f88411fe428774bc0a9bb69a24756", digest, buffer);
            removeFile(folder, "ivector/final.dubm", 168048,
                "8c5d7dd69d2122313baaf19f61f35dd3fa18b70c62ac0687e311e1c46e6daca7", digest, buffer);
            removeFile(folder, "ivector/global_cmvn.stats", 1080,
                "33be09afcc80059847a275c3d043b51f1ab954c7c2438ddbbf4745e8ba144ff9", digest, buffer);
            removeFile(folder, "ivector/final.ie", 8288887,
                "3f37faf90c375b9e4740b569398b5829ed9cc07d19be6d441f72c3b71d7efcc6", digest, buffer);
            removeFile(folder, "ivector/online_cmvn.conf", 95,
                "a2f3571754b64297cb7efb2e7ca3df61995c5a45fcbb97188f90613552bb2dfe", digest, buffer);
            removeFile(folder, "ivector/final.mat", 44975,
                "ddd83586dc5f928cda8738b922c85ffe38fc789cb5f9151a712ca12f37265382", digest, buffer);
            removeFile(folder, "README", 199,
                "c0cf286e4f7783306c5f6469b37db69228fb16803b03cae661edb2d7bba64ebb", digest, buffer);
            removeFile(folder, ".ready", 0,
                "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", digest, buffer);
            for (String name : new String[]{"graph/phones", "graph", "am", "conf", "ivector", ""}) {
                Path dir = folder.resolve(name);
                if (plainDirectory(folder, dir)) dir.toFile().delete(); // Only if empty.
            }
        } catch (IOException | NoSuchAlgorithmException ignored) {
            // Inaccessible or incomplete caches must not block transcription.
        }
    }

    private static boolean plainDirectory(Path folder, Path dir) {
        for (Path p = dir; p != null && p.startsWith(folder); p = p.getParent())
            if (!Files.isDirectory(p, NOFOLLOW_LINKS)) return false;
        return true;
    }

    private static void removeFile(Path folder, String path, long size, String expected,
                                   MessageDigest digest, byte[] buffer) throws IOException {
        Path file = folder.resolve(path);
        if (!plainDirectory(folder, file.getParent()) || !Files.isRegularFile(file, NOFOLLOW_LINKS)
                || Files.size(file) != size) return;
        digest.reset();
        try (InputStream in = Files.newInputStream(file)) {
            int count;
            while ((count = in.read(buffer)) != -1) digest.update(buffer, 0, count);
        }
        byte[] actual = digest.digest();
        for (int i = 0; i < actual.length; i++) {
            int value = Integer.parseInt(expected.substring(i * 2, i * 2 + 2), 16);
            if ((actual[i] & 255) != value) return;
        }
        Files.delete(file);
    }
}
