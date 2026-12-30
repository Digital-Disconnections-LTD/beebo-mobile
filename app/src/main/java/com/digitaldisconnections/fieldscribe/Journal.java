package com.digitaldisconnections.fieldscribe;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;
import java.util.HashSet;
import java.util.Set;
import java.util.Collections;

final class Journal {
    final File folder;
    private final SharedPreferences db;
    private final Context app;

    Journal(Context app) {
        this.app = app;
        folder = new File(app.getFilesDir(), "recordings");
        folder.mkdirs();
        db = app.getSharedPreferences("journal", Context.MODE_PRIVATE);
    }

    List<File> search(String query) {
        File[] files = folder.listFiles(f -> f.isFile() && f.getName().endsWith(".wav"));
        if (files == null) return new ArrayList<>();
        Arrays.sort(files, Comparator.comparing(this::pinned).thenComparingLong(File::lastModified).reversed());
        NoteSearch phrase = new NoteSearch(query);
        if (phrase.empty()) return Arrays.asList(files);
        List<File> found = new ArrayList<>();
        for (File file : files) {
            if (phrase.find(title(file)) != null || phrase.find(text(file)) != null
                    || phrase.find(notes(file)) != null) found.add(file);
        }
        return found;
    }

    boolean pinned(File file) { return db.getBoolean(file.getName() + "pinned", false); }

    void pin(File file) {
        db.edit().putBoolean(file.getName() + "pinned", !pinned(file)).apply();
    }

    List<Integer> markers(File file) {
        List<Integer> result = new ArrayList<>();
        try {
            JSONArray data = new JSONArray(db.getString(file.getName() + "markers", "[]"));
            for (int i = 0; i < data.length(); i++) {
                int ms = data.getInt(i);
                if (ms >= 0 && ms <= Playback.duration(file)) result.add(ms);
            }
        } catch (JSONException ignored) { /* Keep any valid marker prefix. */ }
        return result;
    }

    void markers(File file, List<Integer> positions) {
        db.edit().putString(file.getName() + "markers", new JSONArray(positions).toString()).apply();
    }

    String title(File file) {
        String name = db.getString(file.getName() + "title", "").trim();
        return name.isEmpty() ? "Voice note" : name;
    }

    String notes(File file) { return db.getString(file.getName() + "notes", ""); }
    String text(File file) { return db.getString(file.getName() + "text", ""); }
    String status(File file) { return db.getString(file.getName() + "status", ""); }

    void title(File file, String name) {
        db.edit().putString(file.getName() + "title", name).apply();
    }

    void notes(File file, String notes) {
        db.edit().putString(file.getName() + "notes", notes).apply();
    }

    void recognizing(File file) {
        db.edit().putString("unfinished", file.getName()).apply();
    }

    boolean recoverRecognition() {
        String name = db.getString("unfinished", null);
        if (name == null) return false;
        if (new File(folder, name).isFile())
            status(new File(folder, name), "Transcription interrupted. Retry when you’re ready.");
        db.edit().remove("unfinished").apply();
        return true;
    }

    void status(File file, String message) {
        db.edit().putString(file.getName() + "status", message).remove(file.getName() + "queued")
            .remove("unfinished").apply();
    }

    // These receipt-related commits run on the serial import worker. Persist
    // the note before moving the cursor to the next source in the selection.
    boolean queued(File file) { return db.getBoolean(file.getName() + "queued", false); }

    boolean prepare(ImportBatch batch) {
        String key = batch.destination(this).getName();
        // The active ID is independent of the receipt. A failed preference
        // commit can change an in-memory cursor while disk still has the old one.
        return db.edit().putString("activeImport", batch.id)
            .putString(key + "title", batch.title()).putBoolean(key + "queued", true)
            .putString(key + "status", "Transcription pending. Resume the import from your notebook.").commit();
    }

    boolean settle(File file, Transcript result, String warning) {
        if (!queued(file) || !file.isFile()) return true;
        if (new EditDraft(file).exists()) warning = "Draft kept. Finish editing before transcribing again.";
        String key = file.getName();
        SharedPreferences.Editor edit = warning == null ? writing(file, result)
            : db.edit().putString(key + "status", warning).remove(key + "queued");
        return commitTranscript(key, edit);
    }

    boolean discardPreparation(File file) {
        if (file.exists() || !queued(file)) return true;
        String key = file.getName();
        return db.edit().remove(key + "title").remove(key + "status").remove(key + "queued").commit();
    }

    // Keep the original journal keys and text readable. A missing, damaged or
    // out-of-date timeline must never replace a user's existing transcript.
    Transcript read(File file) {
        String key = file.getName();
        String text = text(file);
        String data = db.getString(key + "timeline", null);
        if (data != null) {
            try {
                JSONArray list = new JSONArray(data);
                List<Transcript.Cue> cues = new ArrayList<>();
                int previous = 0;
                for (int i = 0; i < list.length(); i++) {
                    JSONArray row = list.getJSONArray(i);
                    int start = row.getInt(0), end = row.getInt(1);
                    if (start < previous || end <= start || end > Wave.MAX / 32) break;
                    Object speaker = row.opt(4);
                    cues.add(new Transcript.Cue(start, end, row.getString(2),
                        row.isNull(3) ? null : row.getString(3),
                        speaker instanceof String ? SpeakerName.parse((String) speaker) : null));
                    previous = end;
                }
                Transcript parsed = new Transcript(cues, db.getBoolean(key + "clean", false));
                if (parsed.timed() && cues.size() == list.length()) {
                    if (parsed.text().equals(text)) return parsed;
                    // Formatting rules can evolve. Retain the exact saved wording when
                    // every old line still maps unambiguously to a single timed cue.
                    String[] saved = text.split("\n", -1);
                    if (saved.length == cues.size()) {
                        for (int i = 0; i < saved.length; i++) {
                            Transcript.Cue cue = cues.get(i);
                            if (!saved[i].equals(cue.words(parsed.clean)))
                                cues.set(i, new Transcript.Cue(cue.start, cue.end, cue.original, saved[i], cue.speaker));
                        }
                        Transcript recovered = new Transcript(cues, parsed.clean);
                        if (recovered.text().equals(text)) return recovered;
                    }
                }
            } catch (JSONException invalid) { /* Keep the readable text. */ }
        }
        return Transcript.untimed(text);
    }

    boolean write(File file, Transcript result) {
        if (!commitTranscript(file.getName(), writing(file, result))) return false;
        new EditDraft(file).clear();
        return true;
    }

    // A name changes only the timeline. Do not reformat thousands of
    // unchanged words, consume a draft, or clear an existing retry notice.
    boolean writeSpeakers(File file, Transcript result) {
        String key = file.getName();
        if (!result.timed() || !db.contains(key + "timeline")) return false;
        return commitTranscript(key, db.edit().putString(key + "timeline", timeline(result)));
    }

    private boolean commitTranscript(String key, SharedPreferences.Editor update) {
        // A failed SharedPreferences commit can already be visible in memory.
        // Restore exactly the keys touched by writing/settle so a later notes
        // save cannot silently publish a failed edit or advance an import.
        SharedPreferences.Editor restore = db.edit();
        for (String name : new String[]{key + "text", key + "timeline", key + "title", key + "status", "unfinished"})
            restore.putString(name, db.getString(name, null));
        for (String name : new String[]{key + "clean", key + "queued"}) {
            if (db.contains(name)) restore.putBoolean(name, db.getBoolean(name, false));
            else restore.remove(name);
        }
        try {
            if (update.commit()) return true;
        } catch (RuntimeException failure) {
            // Storage can become unavailable after the in-memory edit.
        }
        restore.apply();
        return false;
    }

    private static String timeline(Transcript result) {
        JSONArray entries = new JSONArray();
        for (Transcript.Cue cue : result.cues) {
            JSONArray row = new JSONArray().put(cue.start).put(cue.end).put(cue.original)
                .put(cue.correction == null ? JSONObject.NULL : cue.correction);
            if (cue.speaker != null) row.put(cue.speaker);
            entries.put(row);
        }
        return entries.toString();
    }

    private SharedPreferences.Editor writing(File file, Transcript result) {
        String key = file.getName();
        String text = result.text();
        SharedPreferences.Editor edit = db.edit().putString(key + "text", text).remove("unfinished").remove(key + "status").remove(key + "queued");
        if (result.timed()) {
            edit.putString(key + "timeline", timeline(result)).putBoolean(key + "clean", result.clean);
        } else {
            edit.remove(key + "timeline").remove(key + "clean");
        }
        if (!db.contains(key + "title") && !text.trim().isEmpty()) {
            String[] parts = text.trim().split("\\s+", 6);
            String title = String.join(" ", Arrays.copyOf(parts, Math.min(5, parts.length)));
            if (title.length() <= 120)
                edit.putString(key + "title", Character.toUpperCase(title.charAt(0)) + title.substring(1));
        }
        return edit;
    }

    boolean removed(File file) {
        return db.getStringSet("removedImports", Collections.emptySet()).contains(file.getName());
    }

    int removedCount(ImportBatch batch) {
        int count = 0;
        for (String name : db.getStringSet("removedImports", Collections.emptySet())) {
            if (name.startsWith("import-" + batch.id + "-") && !new File(folder, name).isFile()) count++;
        }
        return count;
    }

    boolean forgetRemoved() {
        return db.edit().remove("activeImport").remove("removedImports").commit();
    }

    boolean delete(File file) {
        // A stale receipt can outlive its most recent cursor update. Commit
        // the opaque ID independently before deletion. It expires when the
        // batch receipt has been durably cleared. No title or text is kept.
        String active = db.getString("activeImport", null);
        if ((active != null && file.getName().startsWith("import-" + active + "-"))
                || ImportBatch.includes(app, file)) {
            Set<String> removed = new HashSet<>(db.getStringSet("removedImports", Collections.emptySet()));
            removed.add(file.getName());
            if (!db.edit().putStringSet("removedImports", removed).commit()) return false;
        }
        if (!file.delete()) return false;
        new EditDraft(file).clear();
        SharedPreferences.Editor edit = db.edit();
        for (String key : new String[]{"title", "notes", "text", "timeline", "clean", "status", "markers", "pinned", "queued"})
            edit.remove(file.getName() + key);
        return edit.commit();
    }
}
