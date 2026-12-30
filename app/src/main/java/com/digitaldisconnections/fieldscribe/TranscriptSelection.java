package com.digitaldisconnections.fieldscribe;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Bundle;
import org.json.JSONArray;
import org.json.JSONException;

import java.io.File;
import java.util.LinkedHashSet;
import java.util.UUID;

/** Picker state contains only private WAV identifiers, never note text. */
final class TranscriptSelection {
    private static final String KEY = "transcriptSelection";
    private final SharedPreferences store;
    private final String token;
    private final LinkedHashSet<File> entries = new LinkedHashSet<>();

    TranscriptSelection(Context context) {
        store = context.getSharedPreferences(KEY, Context.MODE_PRIVATE);
        token = UUID.randomUUID().toString();
    }

    boolean toggle(File file, Journal journal) {
        if (entries.remove(file)) return true;
        if (!file.isFile() || journal.text(file).trim().isEmpty()) return false;
        entries.add(file);
        return true;
    }

    int order(File file) {
        int n = 0;
        if (entries.contains(file)) {
            for (File entry : entries) {
                n++;
                if (entry.equals(file)) return n;
            }
        }
        return 0;
    }

    int size() { return entries.size(); }
    File[] files() { return entries.toArray(new File[0]); }

    void save(Bundle state) {
        // A large library must not become a large Android saved-state parcel.
        JSONArray names = new JSONArray();
        for (File entry : entries) names.put(entry.getName());
        store.edit().putString("id", token).putString("names", names.toString()).apply();
        state.putString(KEY, token);
    }

    static TranscriptSelection restore(Context context, Bundle state, Journal journal) {
        String id = state.getString(KEY);
        if (id == null) return null;
        TranscriptSelection selection = new TranscriptSelection(context);
        if (!id.equals(selection.store.getString("id", null))) return null;
        try {
            JSONArray names = new JSONArray(selection.store.getString("names", "[]"));
            for (int i = 0; i < names.length(); i++) {
                String name = names.getString(i);
                if (name.contains("/") || !name.endsWith(".wav")) return null;
                File file = new File(journal.folder, name);
                if (!selection.toggle(file, journal)) return null;
            }
            return selection;
        } catch (JSONException invalid) {
            return null;
        }
    }

    void discard() { store.edit().clear().apply(); }
}
