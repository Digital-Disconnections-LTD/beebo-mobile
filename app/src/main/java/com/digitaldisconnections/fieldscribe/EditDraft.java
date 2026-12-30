package com.digitaldisconnections.fieldscribe;

import android.util.AtomicFile;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;

/** At most one open, unsaved dialog per recording. Never put an editor's
 * contents on Binder. A draft belongs to the exact cue and base wording. */
final class EditDraft {
    private static final int MAGIC = 0x42445231;
    private final AtomicFile store;
    private final String name;

    EditDraft(File recording) {
        name = recording.getName();
        store = new AtomicFile(new File(recording.getParentFile(), name + ".draft"));
    }

    void clear() { store.delete(); }
    boolean exists() {
        File base = store.getBaseFile();
        return base.isFile() || new File(base.getPath() + ".bak").isFile();
    }

    static final class Value {
        final int index, cursor;
        final String text;
        Value(int index, int cursor, String text) {
            this.index = index;
            this.cursor = cursor;
            this.text = text;
        }
    }

    private byte[] identity(int index, String title, Transcript transcript) {
        try {
            String base = title;
            if (index >= 0) {
                Transcript.Cue cue = transcript.cues.get(index);
                base = cue.start + ":" + cue.end + ":" + cue.words(transcript.clean);
            }
            return MessageDigest.getInstance("SHA-256").digest(
                (name + ":" + index + ":" + base).getBytes(StandardCharsets.UTF_8));
        } catch (NoSuchAlgorithmException unavailable) {
            throw new AssertionError(unavailable);
        }
    }

    void save(int index, int cursor, String text, String title, Transcript transcript) throws IOException {
        byte[] fingerprint = identity(index, title, transcript);
        byte[] bytes = text.getBytes(StandardCharsets.UTF_8);
        FileOutputStream stream = store.startWrite();
        try {
            DataOutputStream out = new DataOutputStream(new BufferedOutputStream(stream));
            out.writeInt(MAGIC);
            out.writeInt(index);
            out.writeInt(cursor);
            out.write(fingerprint);
            out.writeInt(bytes.length);
            out.write(bytes);
            out.flush();
            store.finishWrite(stream);
        } catch (IOException | RuntimeException e) {
            store.failWrite(stream);
            throw e;
        }
    }

    Value read(String title, Transcript transcript) {
        if (!exists()) return null;
        try (DataInputStream in = new DataInputStream(new BufferedInputStream(store.openRead()))) {
            if (in.readInt() != MAGIC) return null;
            int index = in.readInt(), cursor = in.readInt();
            if (index < -1 || index >= transcript.cues.size()) return null;
            byte[] fingerprint = new byte[32];
            in.readFully(fingerprint);
            if (!MessageDigest.isEqual(fingerprint, identity(index, title, transcript))) return null;
            int size = in.readInt();
            if (size < 0 || size > 1500000) return null;
            byte[] bytes = new byte[size];
            in.readFully(bytes);
            if (in.read() != -1) return null;
            return new Value(index, cursor, new String(bytes, StandardCharsets.UTF_8));
        } catch (IOException badDraft) {
            return null;
        }
    }
}
