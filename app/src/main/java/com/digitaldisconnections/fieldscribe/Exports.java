package com.digitaldisconnections.fieldscribe;

import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.PersistableBundle;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Toast;
import androidx.core.content.FileProvider;

import java.io.File;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import com.digitaldisconnections.fieldscribe.TranscriptExport.Format;

final class Exports {
    private static final ExecutorService writer = Executors.newSingleThreadExecutor();
    private final MainActivity host;
    private final Journal journal;
    private final File file;
    private CheckBox speakers, notes;
    private AlertDialog dialog;

    Exports(MainActivity host, File file) {
        this.host = host;
        this.journal = host.journal;
        this.file = file;
    }

    private CheckBox option(LinearLayout box, int label) {
        Ui ui = host.ui;
        CheckBox check = new CheckBox(host);
        check.setText(label);
        check.setTextSize(16);
        check.setTextColor(ui.ink);
        check.setMinHeight(ui.dp(48));
        check.setSaveEnabled(false);
        check.setChecked(false);
        ui.add(box, check);
        return check;
    }

    private Button offer(LinearLayout box, int label, Runnable task) {
        Button button = host.ui.button(box, host.getString(label), 0, 0, host.ui.accent, () -> {
            dialog.dismiss();
            task.run();
        });
        button.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        return button;
    }

    private void divider(LinearLayout box) {
        Ui ui = host.ui;
        ui.gap(box, 4);
        View line = new View(host);
        line.setBackgroundColor(ui.line);
        box.addView(line, -1, ui.dp(1));
        ui.gap(box, 4);
    }

    private TranscriptExport request(Format format) {
        return new TranscriptExport(format, notes != null && notes.isChecked(), speakers != null && speakers.isChecked());
    }

    AlertDialog present() {
        Ui ui = host.ui;
        ScrollView scroll = new ScrollView(host);
        LinearLayout box = ui.column(null);
        ui.pad(box, 14, 6);
        scroll.addView(box);
        Transcript result = journal.read(file);
        boolean words = !journal.text(file).trim().isEmpty();
        String myNotes = journal.notes(file);
        if (words && !result.speakerOptions().isEmpty()) speakers = option(box, R.string.include_speakers);
        if (!myNotes.trim().isEmpty()) notes = option(box, R.string.include_notes);
        if (words || notes != null) {
            if (speakers != null || notes != null) divider(box);
            Button[] actions = {
                offer(box, R.string.copy_text, () -> copy(request(Format.TXT).render(result, myNotes))),
                offer(box, R.string.share_text, () -> share(request(Format.TXT).render(result, myNotes))),
                offer(box, R.string.save_text, () -> save(Format.TXT)),
                offer(box, R.string.save_markdown, () -> save(Format.MARKDOWN))
            };
            if (!words) {
                for (Button action : actions) enabled(action, false);
                notes.setOnCheckedChangeListener((v, checked) -> {
                    for (Button action : actions) enabled(action, checked);
                });
            }
            if (words && result.timed()) {
                divider(box);
                offer(box, R.string.save_subrip, () -> save(Format.SRT));
                offer(box, R.string.save_webvtt, () -> save(Format.VTT));
            }
            divider(box);
        }
        offer(box, R.string.share_audio, this::audio);
        dialog = new AlertDialog.Builder(host).setTitle(R.string.export_title)
            .setView(scroll).setNegativeButton(android.R.string.cancel, null).show();
        ui.compactButtons(dialog);
        return dialog;
    }

    private void enabled(Button action, boolean available) {
        action.setEnabled(available);
        action.setTextColor(available ? host.ui.accent : host.ui.muted);
    }

    private void save(Format format) {
        String base = journal.title(file).replaceAll("[\\\\/:*?\"<>|\\p{Cntrl}\\p{Cf}]", "_");
        if (base.codePointCount(0, base.length()) > 60) base = base.substring(0, base.offsetByCodePoints(0, 60)).trim();
        TranscriptExport export = request(format);
        String name = base + (export.notes ? " with notes" : "") + format.extension;
        host.save(export.key(), format.mime, name);
    }

    private boolean fits(String value) {
        if (value.length() < 120000) return true;
        host.toast("This transcript is too long for the clipboard or share sheet. Save a text file instead.");
        return false;
    }

    private void copy(String value) {
        if (!fits(value)) return;
        ClipData clip = ClipData.newPlainText("Beebo", value);
        PersistableBundle extras = new PersistableBundle();
        extras.putBoolean("android.content.extra.IS_SENSITIVE", true);
        clip.getDescription().setExtras(extras);
        try {
            host.getSystemService(ClipboardManager.class).setPrimaryClip(clip);
            if (android.os.Build.VERSION.SDK_INT < 33) host.toast("Copied.");
        } catch (RuntimeException unavailable) {
            host.toast("Couldn’t copy. Try exporting a text file.");
        }
    }

    private void share(String text) {
        if (!fits(text)) return;
        launch(new Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text));
    }

    static String audioName(String title) {
        String base = title.replaceAll("[\\\\/:*?\"<>|\\p{Cntrl}\\p{Cf}]", "_")
            .replaceFirst("(?i)\\.(?:wav|mp3|m4a)$", "").replaceAll("^[. ]+|[. ]+$", "");
        if (base.isEmpty()) base = "Recording";
        if (base.codePointCount(0, base.length()) > 60) base = base.substring(0, base.offsetByCodePoints(0, 60));
        return base + ".wav";
    }

    static Uri audioUri(Context context, File file, String title) {
        return FileProvider.getUriForFile(context, context.getPackageName() + ".audio", file, audioName(title));
    }

    private void audio() {
        Uri uri = audioUri(host, file, journal.title(file));
        Intent send = new Intent(Intent.ACTION_SEND).setType("audio/wav").putExtra(Intent.EXTRA_STREAM, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        send.setClipData(ClipData.newRawUri("Recording", uri));
        launch(send);
    }

    private void launch(Intent intent) {
        try { host.startActivity(Intent.createChooser(intent, "Share")); }
        catch (RuntimeException unavailable) { host.toast("Couldn’t open the share sheet."); }
    }

    static void combined(Journal journal, File[] files, OutputStream out) throws IOException {
        if (files.length == 0 || out == null) throw new IOException();
        for (int i = 0; i < files.length; i++) {
            File file = files[i];
            String words = journal.text(file);
            if (!file.isFile() || words.trim().isEmpty()) throw new IOException();
            if (i > 0) out.write("\n\n".getBytes(StandardCharsets.UTF_8));
            out.write(journal.title(file).getBytes(StandardCharsets.UTF_8));
            out.write("\n\n".getBytes(StandardCharsets.UTF_8));
            out.write(words.getBytes(StandardCharsets.UTF_8));
        }
    }

    static void writeSelected(MainActivity host, Uri uri) {
        Context app = host.getApplicationContext();
        Journal journal = host.journal;
        File[] files = host.selection.files();
        writer.execute(() -> {
            try (OutputStream out = app.getContentResolver().openOutputStream(uri, "wt")) {
                combined(journal, files, out);
            } catch (IOException | RuntimeException failure) {
                report(app, "Couldn’t save these transcripts. Try a different location.");
                return;
            }
            report(app, files.length == 1 ? "Saved 1 transcript." : "Saved " + files.length + " transcripts.");
        });
    }

    private static void report(Context app, String message) {
        new Handler(Looper.getMainLooper()).post(() -> Toast.makeText(app, message, Toast.LENGTH_LONG).show());
    }

    static void write(MainActivity host, File file, String format, Uri uri) {
        Context app = host.getApplicationContext();
        Journal journal = host.journal;
        Transcript result = journal.read(file);
        String notes = journal.notes(file);
        writer.execute(() -> {
            String message;
            try {
                String text = TranscriptExport.from(format).render(result, notes);
                if (text.trim().isEmpty()) throw new IOException();
                try (OutputStream stream = app.getContentResolver().openOutputStream(uri, "wt")) {
                    if (stream == null) throw new IOException();
                    stream.write(text.getBytes(StandardCharsets.UTF_8));
                }
                message = "File saved.";
            } catch (IOException | RuntimeException failure) {
                message = "Couldn’t save this file. Try a different location.";
            }
            report(app, message);
        });
    }
}
