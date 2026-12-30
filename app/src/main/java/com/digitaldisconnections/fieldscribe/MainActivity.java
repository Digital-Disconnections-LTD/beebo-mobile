package com.digitaldisconnections.fieldscribe;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.media.AudioManager;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.inputmethod.InputMethodManager;
import android.widget.FrameLayout;
import android.widget.ListView;
import android.widget.Toast;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;

import java.io.File;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.Scanner;

import static com.digitaldisconnections.fieldscribe.Ui.*;

public class MainActivity extends Activity {
    private static final String MIC = android.Manifest.permission.RECORD_AUDIO;
    private static final int MICROPHONE = 10, IMPORT = 17, SAVE = 18, REAUTHORIZE = 19;
    static final String GUIDANCE = "Allow microphone access to record. You can still import audio.";
    private final Handler handler = new Handler(Looper.getMainLooper());
    private FrameLayout root;
    private boolean requestingMic, startOnResume, visible, working;
    private SupportDialog support;
    private RecorderView recorder;
    private EditorView editor;
    private File current;
    private String pendingExport;
    private int restorePosition;
    private boolean restoreNotes;
    private Bundle pendingEditor;
    private int notebookRow, notebookOffset;

    TranscriptSelection selection;
    Ui ui;
    VoiceJobs jobs;
    Journal journal;
    String query = "";

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        ui = new Ui(this);
        jobs = ((BeeboApp) getApplication()).jobs;
        journal = jobs.journal;
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        root = new FrameLayout(this);
        root.setFocusableInTouchMode(true);
        root.setBackgroundColor(ui.paper);
        ViewCompat.setOnApplyWindowInsetsListener(root, (v, insets) -> {
            Insets padding = insets.getInsets(WindowInsetsCompat.Type.systemBars()
                | WindowInsetsCompat.Type.ime() | WindowInsetsCompat.Type.displayCutout());
            v.setPadding(padding.left, padding.top, padding.right, padding.bottom);
            return insets;
        });
        setContentView(root);
        if (state != null) {
            selection = TranscriptSelection.restore(this, state, journal);
            query = state.getString("query", "");
            pendingExport = state.getString("export");
            restoreNotes = state.getBoolean("notes");
            restorePosition = state.getInt("position");
            pendingEditor = state.getBundle("editor");
            notebookRow = state.getInt("notebookRow");
            notebookOffset = state.getInt("notebookOffset");
            String name = state.getString("open");
            if (name != null) current = new File(journal.folder, name);
        }
        support = new SupportDialog(this, ui.paper, ui.ink, HONEY, INK);
        support.prepare(() -> visible && current == null && selection == null && pendingExport == null
            && !requestingMic && !startOnResume && !working && query.isEmpty()
            && jobs.active == null && jobs.completed == null && jobs.pending == null
            && !jobs.recoveringAtLaunch && jobs.error == null && jobs.summary == null);
    }

    @Override protected void onSaveInstanceState(Bundle state) {
        super.onSaveInstanceState(state);
        if (current != null) state.putString("open", current.getName());
        if (selection != null) selection.save(state);
        state.putString("query", query);
        state.putString("export", pendingExport);
        if (root.getChildAt(0) instanceof ListView) rememberNotebook((ListView) root.getChildAt(0));
        state.putInt("notebookRow", notebookRow);
        state.putInt("notebookOffset", notebookOffset);
        if (editor != null) {
            state.putInt("position", editor.position());
            state.putBoolean("notes", editor.notesVisible());
            state.putBundle("editor", editor.saved());
        }
    }

    @Override protected void onResume() {
        super.onResume();
        visible = true;
        if (root.getChildCount() == 0 || jobs.active != null || jobs.completed != null || working) showJob();
        if (startOnResume) {
            startOnResume = false;
            begin();
        }
    }

    @Override protected void onPause() {
        support.pause();
        visible = false;
        root.setKeepScreenOn(false);
        handler.removeCallbacksAndMessages(null);
        if (editor != null) editor.pause();
        super.onPause();
    }

    @Override protected void onStop() {
        requestingMic = false;
        startOnResume = false;
        jobs.stop(Recording.End.BACKGROUND);
        super.onStop();
    }

    // onUserInteraction also fires when Android backgrounds the activity.
    @Override public boolean dispatchTouchEvent(MotionEvent event) {
        if (support != null && event.getActionMasked() == MotionEvent.ACTION_DOWN) support.userAction();
        return super.dispatchTouchEvent(event);
    }

    @Override public boolean dispatchKeyEvent(KeyEvent event) {
        if (support != null && event.getAction() == KeyEvent.ACTION_DOWN) support.userAction();
        return super.dispatchKeyEvent(event);
    }

    @Override protected void onPostResume() {
        super.onPostResume();
        support.resume();
    }

    @Override protected void onDestroy() {
        support.dismiss();
        if (editor != null) editor.close();
        if (recorder != null) recorder.close();
        super.onDestroy();
    }

    private void replace(View content) {
        InputMethodManager keyboard = getSystemService(InputMethodManager.class);
        keyboard.hideSoftInputFromWindow(root.getWindowToken(), 0);
        root.removeAllViews();
        root.addView(content, -1, -1);
        root.requestFocus();
        root.setKeepScreenOn(false);
    }

    private void closeEditor() {
        if (editor != null) editor.close();
        editor = null;
    }

    void rememberNotebook(ListView list) {
        notebookRow = list.getFirstVisiblePosition();
        notebookOffset = list.getChildCount() == 0 ? 0 : list.getChildAt(0).getTop();
    }

    void select(File first) {
        selection = new TranscriptSelection(this);
        if (first != null && !selection.toggle(first, journal)) {
            selection = null;
            toast("Transcribe this recording before selecting it.");
            return;
        }
        home();
    }

    void doneSelecting() {
        selection.discard();
        selection = null;
        home();
    }

    void home() {
        current = null;
        pendingEditor = null;
        closeEditor();
        NotebookView notebook = new NotebookView(this);
        ListView list = notebook.build();
        if (selection == null) replace(list);
        else {
            android.widget.LinearLayout body = ui.column(null);
            ui.add(body, list);
            ui.grow(list);
            notebook.selectionBar(body);
            replace(body);
        }
        if ((notebookRow > 0 || notebookOffset != 0) && jobs.pending == null)
            list.setSelectionFromTop(Math.min(notebookRow, list.getCount() - 1), notebookOffset);
        notebookRow = notebookOffset = 0;
        setTitle("Beebo");
        support.homeReady();
    }

    void open(File file) {
        if (!file.isFile()) { home(); return; }
        closeEditor();
        current = file;
        editor = new EditorView(this, file, restorePosition, restoreNotes, pendingEditor != null);
        Bundle restore = pendingEditor;
        pendingEditor = null;
        restoreNotes = false;
        restorePosition = 0;
        replace(editor.build());
        editor.restore(restore);
        setTitle(journal.title(file));
    }

    void retry(File file) {
        if (jobs.active != null) return;
        jobs.retry(file);
        showJob();
    }

    void sample() {
        if (jobs.active != null) return;
        jobs.sample();
        showJob();
    }

    void showJob() {
        handler.removeCallbacksAndMessages(null);
        if (!visible) return;
        if (jobs.active != null) {
            working = true;
            closeEditor();
            if (recorder == null || !recorder.matches(jobs.active)) {
                if (recorder != null) recorder.close();
                recorder = new RecorderView(this, jobs.active);
                replace(recorder.build());
            }
            recorder.refresh();
            root.setKeepScreenOn(jobs.active.capture != null && jobs.active.capture.take.active()
                && !jobs.active.capture.paused());
            handler.postDelayed(this::showJob, 90);
            return;
        }
        if (jobs.summary != null && working) query = "";
        working = false;
        if (recorder != null) recorder.close();
        recorder = null;
        if (jobs.completed != null) {
            current = jobs.completed;
            jobs.completed = null;
            query = "";
            pendingEditor = null;
            restoreNotes = false;
            restorePosition = 0;
            notebookRow = notebookOffset = 0;
        }
        if (current != null) open(current); else home();
    }

    @Override public void onBackPressed() {
        support.userAction();
        if (jobs.active != null) {
            if (recorder != null) recorder.back();
        } else if (current != null) home();
        else if (selection != null) doneSelecting();
        else if (!query.isEmpty()) { query = ""; home(); }
        else super.onBackPressed();
    }

    void begin() {
        if (!visible || requestingMic || jobs.active != null || current != null) return;
        try {
            if (checkSelfPermission(MIC) != PackageManager.PERMISSION_GRANTED) {
                Microphone.requireAvailable(getSystemService(AudioManager.class));
                requestingMic = true;
                requestPermissions(new String[]{MIC}, MICROPHONE);
                return;
            }
            jobs.record();
            showJob();
        } catch (Microphone.Blocked blocked) {
            jobs.error = blocked.start;
            home();
        } catch (RuntimeException unavailable) {
            requestingMic = false;
            jobs.error = "Microphone unavailable. Check access and try again.";
            home();
        }
    }

    @Override public void onRequestPermissionsResult(int code, String[] permissions, int[] grants) {
        super.onRequestPermissionsResult(code, permissions, grants);
        if (code != MICROPHONE || !requestingMic) return;
        requestingMic = false;
        if (grants.length == 0 || grants[0] != PackageManager.PERMISSION_GRANTED) {
            jobs.error = GUIDANCE;
            home();
        } else if (visible) begin();
        else startOnResume = true;
    }

    void chooseAudio() {
        if (jobs.pending != null) {
            toast("Resume or stop the pending import first.");
            return;
        }
        chooseAudio(false);
    }

    void resumeImport(Uri replacement, boolean skip) {
        working = true;
        jobs.resumeImport(replacement, skip);
        showJob();
    }

    void chooseAudio(boolean reauthorize) {
        Intent picker = new Intent(Intent.ACTION_OPEN_DOCUMENT).setType("audio/*")
            .addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, !reauthorize)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
        try {
            startActivityForResult(picker, reauthorize ? REAUTHORIZE : IMPORT);
        } catch (ActivityNotFoundException | SecurityException unavailable) {
            toast("No file picker is available.");
        }
    }

    void permissions() {
        try {
            startActivity(new Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", getPackageName(), null)));
        } catch (ActivityNotFoundException | SecurityException unavailable) {
            toast("Open Settings and choose Beebo to review microphone access.");
        }
    }

    void save(String format, String mime, String name) {
        pendingExport = format;
        try {
            startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE).setType(mime).putExtra(Intent.EXTRA_TITLE, name), SAVE);
        } catch (ActivityNotFoundException | SecurityException unavailable) {
            pendingExport = null;
            toast("No file picker is available.");
        }
    }

    @Override protected void onActivityResult(int code, int status, Intent data) {
        super.onActivityResult(code, status, data);
        support.userAction();
        Uri uri = status == RESULT_OK && data != null ? data.getData() : null;
        if (code == REAUTHORIZE && uri != null && jobs.pending != null && jobs.pending.needsFile) {
            resumeImport(uri, false);
        } else if (code == IMPORT && status == RESULT_OK && data != null && jobs.active == null) {
            LinkedHashSet<Uri> selected = new LinkedHashSet<>();
            if (uri != null) selected.add(uri);
            ClipData selection = data.getClipData();
            if (selection != null) {
                for (int i = 0; i < selection.getItemCount(); i++) {
                    Uri item = selection.getItemAt(i).getUri();
                    if (item != null) selected.add(item);
                }
            }
            if (selected.isEmpty()) return;
            jobs.importFiles(new ArrayList<>(selected));
            working = true;
            showJob();
        } else if (code == SAVE) {
            if (uri != null && "COMBINED".equals(pendingExport)) {
                if (selection == null || selection.size() == 0) toast("Select the transcripts again to save.");
                else Exports.writeSelected(this, uri);
            } else if (uri != null && pendingExport != null && current != null)
                Exports.write(this, current, pendingExport, uri);
            pendingExport = null;
        }
    }

    void toast(String message) { Toast.makeText(this, message, Toast.LENGTH_LONG).show(); }

    void confirm(String message, String yes, Runnable task) {
        new AlertDialog.Builder(this).setMessage(message).setNegativeButton("Cancel", null)
            .setPositiveButton(yes, (d, w) -> task.run()).show();
    }

    void info() {
        support.showAbout();
    }

    void help(boolean policy) {
        AlertDialog help = new AlertDialog.Builder(this)
            .setTitle(policy ? R.string.privacy_policy : R.string.app_support)
            .setMessage(policy ? getString(R.string.privacy_summary)
                : getString(R.string.support_summary, getString(R.string.import_guide)))
            .setPositiveButton(R.string.open_website, (d, w) ->
                openPage(policy ? R.string.policy_url : R.string.support_url))
            .setNegativeButton("Close", null).show();
        ui.compactButtons(help);
    }

    void credits() {
        showNotice("Credits & licenses", "NOTICE.txt", true);
    }

    private void licenses() {
        String[] labels = {"CC BY 4.0", "Apache License 2.0", "Silero • MIT",
            "ONNX Runtime • MIT", "ONNX Runtime • Third-party notices"};
        String[] files = {"CC-BY-4.0.txt", "Apache-2.0.txt", "SILERO-LICENSE.txt",
            "ORT-LICENSE.txt", "ORT-ThirdPartyNotices.txt"};
        new AlertDialog.Builder(this).setTitle("Licenses")
            .setItems(labels, (dialog, i) -> showNotice(labels[i], files[i], false))
            .setNegativeButton("Close", null).show();
    }

    private void showNotice(String title, String asset, boolean credits) {
        try (InputStream in = getAssets().open(asset);
             Scanner reader = new Scanner(in, "UTF-8")) {
            AlertDialog.Builder dialog = new AlertDialog.Builder(this).setTitle(title)
                .setMessage(reader.useDelimiter("\\A").next()).setNegativeButton("Close", null);
            if (credits) dialog.setPositiveButton("Licenses", (d, w) -> licenses());
            else dialog.setPositiveButton("All licenses", (d, w) -> licenses());
            dialog.show();
        } catch (Exception failure) {
            toast("Couldn’t open the license.");
        }
    }

    void openPage(int address) {
        Uri url = Uri.parse(getString(address));
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, url));
        } catch (ActivityNotFoundException | SecurityException unavailable) {
            new AlertDialog.Builder(this).setTitle(R.string.browser_unavailable)
                .setMessage(url.toString()).setPositiveButton(android.R.string.ok, null).show();
        }
    }
}
