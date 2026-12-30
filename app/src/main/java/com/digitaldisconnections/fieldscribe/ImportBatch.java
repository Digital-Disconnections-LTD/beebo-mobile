package com.digitaldisconnections.fieldscribe;

import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.net.Uri;
import android.os.CancellationSignal;
import android.provider.DocumentsContract;
import android.provider.OpenableColumns;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.DataInputStream;
import java.io.FileInputStream;
import java.util.Arrays;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;

/**
 * A private receipt for an ordered Android document selection. The two
 * checkpoints for each item are a synced WAV (before its atomic rename)
 * and publication of journal text (before advancing the cursor).
 * No microphone or recording request can be represented by this receipt.
 */
final class ImportBatch {
    private static final String STORE = "pending_documents";
    private final Context app;
    private final SharedPreferences receipt;
    final String id;
    final List<Item> items = new ArrayList<>();
    int index, saved, skipped;
    boolean normalized, needsFile, changed;
    private boolean fresh;
    String failedName;

    static final class Item {
        Uri uri;
        String name, digest;
        boolean invalid;
        long bytes = -1, modified = -1;

        Item(Uri uri) { this.uri = uri; }

        Item(JSONObject data) throws JSONException {
            uri = Uri.parse(data.getString("uri"));
            name = data.optString("name", null);
            digest = data.optString("sha256", null);
            invalid = data.optBoolean("invalid");
            bytes = data.optLong("bytes", -1);
            modified = data.optLong("modified", -1);
        }

        JSONObject encode() throws JSONException {
            return new JSONObject().put("uri", uri.toString()).put("name", name)
                .put("bytes", bytes).put("modified", modified)
                .put("sha256", digest).put("invalid", invalid);
        }

        boolean sameDocument(Item now, boolean pickedAgain) {
            if (pickedAgain && digest == null) return name == null || name.equals(now.name);
            if (pickedAgain && !digest.equals(now.digest)) return false;
            return (name == null || name.equals(now.name))
                && (bytes < 0 || bytes == now.bytes)
                && (pickedAgain || modified <= 0 || modified == now.modified);
        }
    }

    private ImportBatch(Context app, String id) {
        this.app = app;
        this.receipt = app.getSharedPreferences(STORE, Context.MODE_PRIVATE);
        this.id = UUID.fromString(id).toString();
    }

    static ImportBatch begin(Context app, List<Uri> selection) throws IOException {
        ImportBatch batch = new ImportBatch(app, UUID.randomUUID().toString());
        if (batch.receipt.contains("batch") || selection.isEmpty()) throw new IOException();
        for (Uri uri : selection) {
            if (!"content".equals(uri.getScheme())) throw new IOException();
            batch.items.add(new Item(uri));
        }
        // Persist the order first. An interrupted fingerprint can only be
        // completed by a deliberate new selection, never a silent rebinding.
        batch.fresh = true;
        try {
            batch.persist();
        } catch (IOException failure) {
            discard(app);
            throw failure;
        }
        return batch;
    }

    static boolean includes(Context app, File file) {
        String raw = app.getSharedPreferences(STORE, Context.MODE_PRIVATE).getString("batch", null);
        if (raw == null) return false;
        try {
            String id = new JSONObject(raw).getString("id");
            return file.getName().startsWith("import-" + id + "-");
        } catch (JSONException invalid) {
            return false;
        }
    }

    static boolean discard(Context app) {
        return app.getSharedPreferences(STORE, Context.MODE_PRIVATE).edit().clear().commit();
    }

    static ImportBatch load(Context app) throws IOException {
        String raw = app.getSharedPreferences(STORE, Context.MODE_PRIVATE).getString("batch", null);
        if (raw == null) return null;
        try {
            JSONObject state = new JSONObject(raw);
            ImportBatch batch = new ImportBatch(app, state.getString("id"));
            batch.index = state.getInt("index");
            batch.saved = state.getInt("saved");
            batch.skipped = state.optInt("skipped");
            batch.normalized = state.getBoolean("normalized");
            batch.needsFile = state.getBoolean("needsFile");
            batch.changed = state.optBoolean("changed");
            batch.failedName = state.optString("failedName", null);
            JSONArray entries = state.getJSONArray("items");
            for (int i = 0; i < entries.length(); i++) {
                Item item = new Item(entries.getJSONObject(i));
                if (!"content".equals(item.uri.getScheme())) throw new IOException();
                batch.items.add(item);
            }
            if (batch.items.isEmpty() || batch.index < 0 || batch.saved < 0 || batch.skipped < 0
                    || batch.saved > batch.index - batch.skipped
                    || batch.index > batch.items.size() || (batch.normalized && batch.needsFile))
                throw new IOException();
            if (!batch.finished() && !batch.normalized && !batch.current().invalid
                    && batch.current().digest == null) batch.needsFile = true;
            return batch;
        } catch (JSONException | IllegalArgumentException bad) {
            throw new IOException("Invalid document receipt", bad);
        }
    }

    void persist() throws IOException {
        try {
            JSONArray entries = new JSONArray();
            for (Item item : items) entries.put(item.encode());
            JSONObject state = new JSONObject().put("id", id).put("index", index).put("saved", saved).put("skipped", skipped)
                .put("normalized", normalized).put("needsFile", needsFile).put("changed", changed)
                .put("failedName", failedName).put("items", entries);
            if (!receipt.edit().putString("batch", state.toString()).commit()) throw new IOException();
        } catch (JSONException failure) {
            throw new IOException(failure);
        }
    }

    boolean finished() { return index == items.size(); }
    Item current() { return items.get(index); }

    String display() { return display(index); }

    private String display(int position) {
        Item item = items.get(position);
        String name = item.name;
        if (name == null) {
            String fallback = item.uri.getLastPathSegment();
            if (fallback != null) name = clean(fallback.substring(fallback.lastIndexOf('/') + 1));
        }
        return name == null ? "File " + (position + 1) : name;
    }

    File destination(Journal book) {
        return new File(book.folder, "import-" + id + "-" + index + ".wav");
    }

    File part(Journal book) {
        return new File(book.folder, "import-" + id + "-" + index + ".part");
    }

    // The final canonical header is only written after the decoder has
    // checked duration, drained its output and written the complete payload.
    // A kill before the receipt checkpoint can still leave this valid WAV.
    boolean readyPart(Journal book) {
        File part = part(book);
        long bytes = part.length() - 44;
        if (bytes <= 0 || bytes > Wave.MAX || bytes % 2 != 0) return false;
        try (DataInputStream in = new DataInputStream(new FileInputStream(part))) {
            byte[] header = new byte[44];
            in.readFully(header);
            return Arrays.equals(header, Wave.header((int) bytes));
        } catch (IOException unavailable) {
            return false;
        }
    }

    String title() {
        String name = display();
        if (items.size() == 1 && name.lastIndexOf('.') > 0)
            name = name.substring(0, name.lastIndexOf('.')).trim();
        return name;
    }

    // A previous process may have published the WAV or the words before
    // committing its next cursor. Deletion is explicit, never inferred from a
    // missing directory or an unreadable file.
    void reconcile(Journal book) throws IOException {
        while (!finished()) {
            File file = destination(book);
            boolean exists = file.isFile();
            if (!stopped() && ((exists && !book.queued(file)) || (!exists && book.removed(file)))) {
                advance(true);
                continue;
            }
            if (exists || book.queued(file) || (current().digest != null && readyPart(book))) {
                normalized = true;
                needsFile = changed = false;
            } else if (!fresh && !normalized && current().digest == null && !current().invalid) {
                needsFile = true;
            }
            return;
        }
    }

    private static String clean(String value) {
        if (value == null) return null;
        value = value.replaceAll("[\\p{Cntrl}\\p{Cf}]", " ").trim();
        if (value.isEmpty()) return null;
        return value.substring(0, Math.min(180, value.length()));
    }

    private Item inspect(Uri uri, CancellationSignal signal) {
        Item item = new Item(uri);
        try (Cursor row = app.getContentResolver().query(uri, null, null, null, null, signal)) {
            if (row != null && row.moveToFirst()) {
                int name = row.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                int size = row.getColumnIndex(OpenableColumns.SIZE);
                int time = row.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED);
                if (name >= 0) item.name = clean(row.getString(name));
                if (size >= 0 && !row.isNull(size)) item.bytes = row.getLong(size);
                if (time >= 0 && !row.isNull(time)) item.modified = row.getLong(time);
            }
        } catch (RuntimeException unavailable) {
            // Optional metadata. Opening the descriptor is the authoritative access check.
            signal.throwIfCanceled();
        }
        return item;
    }

    // Called by the serial worker. Finish the entire selection's identities
    // before the first import so later files cannot change during recognition.
    void describe(VoiceJobs.Job job) throws IOException {
        if (!fresh) return;
        fresh = false;
        for (int i = index; i < items.size(); i++) {
            job.signal.throwIfCanceled();
            Uri uri = items.get(i).uri;
            retain(uri);
            items.set(i, inspect(uri, job.signal));
        }
        persist();
        for (int i = index; i < items.size(); i++) {
            job.signal.throwIfCanceled();
            Item item = items.get(i);
            job.index = i + 1;
            job.filename = display(i);
            job.update("Checking file", -1);
            try {
                item.digest = AudioImport.fingerprint(app, item.uri, job.signal, job);
            } catch (AudioImport.InvalidInput invalid) {
                item.invalid = true;
            } catch (IOException | SecurityException unavailable) {
                job.signal.throwIfCanceled();
                // Preserve its position and ask again when we reach this file.
            }
            persist();
        }
    }

    boolean requirePick(boolean mismatch) throws IOException {
        needsFile = true;
        changed |= mismatch;
        persist();
        return false;
    }

    boolean reopen(Uri replacement, VoiceJobs.Job job) throws IOException {
        Item before = current();
        if (replacement == null && (needsFile || before.digest == null)) return requirePick(false);
        Uri source = replacement == null ? before.uri : replacement;
        if (!"content".equals(source.getScheme())) return requirePick(false);
        Item now = inspect(source, job.signal);
        if (replacement != null) {
            try {
                now.digest = AudioImport.fingerprint(app, source, job.signal, job);
            } catch (IOException | SecurityException unavailable) {
                job.signal.throwIfCanceled();
                return requirePick(unavailable instanceof AudioImport.InvalidInput);
            }
        }
        if (!before.sameDocument(now, replacement != null))
            return requirePick(replacement != null && before.digest != null);
        if (replacement != null) {
            if (!before.uri.equals(replacement)) release(before.uri);
            items.set(index, now);
            needsFile = changed = false;
            persist();
            retain(replacement);
        }
        return true;
    }

    void skip() throws IOException {
        skipped++;
        try { advance(false, true); }
        catch (IOException failure) { skipped--; throw failure; }
    }

    void advance(boolean success) throws IOException { advance(success, false); }

    private void advance(boolean success, boolean userSkipped) throws IOException {
        String previousFailure = failedName;
        boolean priorWav = normalized, priorAccess = needsFile, priorChange = changed;
        if (success) saved++;
        else if (!userSkipped) failedName = display();
        index++;
        normalized = needsFile = changed = false;
        try {
            persist();
        } catch (IOException failure) {
            // Keep Resume usable even when the very last cursor update fails.
            index--;
            if (success) saved--;
            failedName = previousFailure;
            normalized = priorWav;
            needsFile = priorAccess;
            changed = priorChange;
            throw failure;
        }
    }

    // The stop marker is independent of the worker's checkpoints. A late
    // save cannot turn an intentional stop into a resumable request.
    // Waiting here orders this explicit stop before dispatching cancellation.
    @android.annotation.SuppressLint("ApplySharedPref")
    synchronized void stop() { receipt.edit().putString("stopped", id).commit(); }
    boolean stopped() { return id.equals(receipt.getString("stopped", null)); }

    private void retain(Uri uri) {
        try {
            app.getContentResolver().takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION);
        } catch (RuntimeException unavailable) {
            // A temporary grant still works in this session. Ask again if it expires.
        }
    }

    private void release(Uri uri) {
        try {
            app.getContentResolver().releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION);
        } catch (RuntimeException unavailable) {
            // Already revoked or never persistable.
        }
    }

    boolean clear() {
        for (Item item : items) release(item.uri);
        if (!discard(app)) return false;
        return new Journal(app).forgetRemoved();
    }
}
