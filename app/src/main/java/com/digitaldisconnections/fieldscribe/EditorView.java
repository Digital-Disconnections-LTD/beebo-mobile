package com.digitaldisconnections.fieldscribe;

import android.app.AlertDialog;
import android.os.Bundle;
import android.text.Editable;
import android.text.InputFilter;
import android.text.TextUtils;
import android.text.TextWatcher;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;

import java.io.File;
import java.text.SimpleDateFormat;
import java.util.Locale;

import static com.digitaldisconnections.fieldscribe.Ui.*;

final class EditorView extends BaseAdapter {
    private final MainActivity host;
    private final Ui ui;
    private final File file;
    private final Journal journal;
    private final int start;
    private final boolean largeType;
    private final int match, matchEnd;
    private Playback playback;
    private Transcript transcript;
    private TextView title;
    private ListView list;
    private LinearLayout tools;
    private Button mode, transcriptTab, notesTab;
    private EditText notes;
    private boolean showingNotes;
    private AlertDialog editor, sheet;
    private SpeakerDialog picker;
    private EditText draft;
    private int editing;
    private final EditDraft pending;
    private boolean draftSaved;

    EditorView(MainActivity host, File file, int start, boolean notes, boolean restoring) {
        this.host = host;
        this.file = file;
        pending = new EditDraft(file);
        showingNotes = notes;
        ui = host.ui;
        largeType = host.getResources().getConfiguration().fontScale >= 1.5f;
        journal = host.journal;
        transcript = journal.read(file);
        NoteSearch search = new NoteSearch(host.query);
        NoteSearch.Hit range = search.cues(transcript);
        match = range == null ? -1 : range.start;
        matchEnd = range == null ? -1 : range.end;
        this.start = !restoring && match >= 0 ? transcript.cues.get(match).start : start;
        if (!restoring && match < 0 && !host.query.trim().isEmpty())
            showingNotes = search.find(journal.text(file)) == null && search.find(journal.notes(file)) != null;
    }

    View build() {
        LinearLayout page = ui.column(null);
        int edge = ui.gutter();
        page.setPadding(ui.dp(edge), ui.dp(4), ui.dp(edge), 0);
        LinearLayout nav = ui.row(page);
        ui.icon(nav, "Back to notebook", R.drawable.ic_back, 0, ui.ink, host::home);
        ImageButton mini = ui.icon(nav, "Play or pause recording", R.drawable.ic_play, HONEY, INK,
            () -> playback.toggle());
        mini.setVisibility(View.GONE);
        ui.flex(ui.column(nav));
        ui.button(nav, host.getString(R.string.export_title), R.drawable.ic_export, 0, ui.accent,
            () -> showSheet(new Exports(host, file).present()));
        ui.icon(nav, "More options", R.drawable.ic_more, 0, ui.ink, this::more);

        list = ui.list();
        page.addView(list);
        ui.grow(list);
        list.setPadding(0, 0, 0, ui.dp(24));
        LinearLayout header = ui.column(null);
        if (!largeType) ui.gap(header, 8);
        LinearLayout line = ui.row(header);
        title = ui.flex(ui.heading(line, journal.title(file), 27, ui.ink));
        title.setMaxLines(3);
        title.setEllipsize(TextUtils.TruncateAt.END);
        title.setOnClickListener(v -> rename());
        ui.icon(line, "Rename note", R.drawable.ic_edit, 0, ui.muted, this::rename);
        String date = new SimpleDateFormat(ui.compact() ? "MMM d, yyyy  ·  h:mm a" : "MMMM d, yyyy  ·  h:mm a",
            Locale.getDefault()).format(file.lastModified());
        ui.text(header, date, 14, ui.muted, false);
        ui.gap(header, largeType ? 8 : 15);
        playback = new Playback(host, file, header, start, largeType);
        String reason = Recording.notice(file);
        if (!reason.isEmpty()) {
            ui.gap(header, 12);
            ui.text(header, reason, 15, ui.error, true);
        }
        ui.gap(header, largeType ? 10 : 18);
        LinearLayout tabs = ui.row(header);
        tabs.setBackground(ui.fill(ui.pale, 18));
        ui.pad(tabs, 4, 4);
        transcriptTab = ui.flex(ui.button(tabs, "Transcript", 0, 0, ui.ink, () -> tab(false)));
        notesTab = ui.flex(ui.button(tabs, "Notes", 0, 0, ui.ink, () -> tab(true)));
        if (ui.compact()) {
            transcriptTab.setLayoutParams(new LinearLayout.LayoutParams(0, -2, 1.4f));
            ui.pad(transcriptTab, 4, 8);
            ui.pad(notesTab, 4, 8);
        }
        if (!largeType) ui.gap(header, 10);
        notes = ui.field(header, journal.notes(file), "Ideas, decisions, next steps…", true);
        notes.setMinLines(8);
        if (showingNotes) {
            NoteSearch.Hit hit = new NoteSearch(host.query).find(notes.getText().toString());
            if (hit != null) revealNote(hit);
        }
        notes.setFilters(new InputFilter[]{new InputFilter.LengthFilter(50000)});
        notes.addTextChangedListener(new TextWatcher() {
            @Override public void afterTextChanged(Editable s) { journal.notes(file, s.toString()); }
            @Override public void beforeTextChanged(CharSequence s, int start, int count, int after) { }
            @Override public void onTextChanged(CharSequence s, int start, int before, int count) { }
        });
        tools = ui.column(header);
        String status = journal.status(file);
        if (!status.isEmpty() || !transcript.timed()) {
            ui.gap(tools, 4);
            if (!status.isEmpty()) ui.text(tools, status, 15, ui.accent, true);
            else if (!journal.text(file).isEmpty())
                ui.text(tools, "Transcribe again for timestamps and captions.", 15, ui.muted, false);
            ui.gap(tools, 6);
            String action = VoiceJobs.NO_SPEECH.equals(status) ? "Try quieter speech"
                : status.isEmpty() ? "Transcribe" : "Retry transcription";
            ui.button(tools, action, 0, ui.cream, ui.ink, this::retry);
            ui.gap(tools, 10);
        }
        // At larger text sizes keep the first passage ahead of secondary controls.
        // The style picker stays available from More on the same screen.
        if (transcript.timed() && !largeType) {
            LinearLayout controls = ui.box(tools, !ui.compact());
            TextView instructions = ui.text(controls, "Tap a time to play.\nTap words to edit.", 14, ui.muted, false);
            if (!ui.compact()) ui.flex(instructions);
            mode = ui.button(controls, "", 0, ui.cream, ui.accent, this::chooseMode);
            refreshMode();
        }
        if (!largeType) ui.gap(tools, 4);
        list.addHeaderView(header, null, false);
        list.setAdapter(this);
        list.setOnScrollListener(new AbsListView.OnScrollListener() {
            @Override public void onScrollStateChanged(AbsListView list, int state) { }
            @Override public void onScroll(AbsListView list, int first, int visible, int total) {
                mini.setVisibility(first > 0 || header.getTop() < -ui.dp(180) ? View.VISIBLE : View.GONE);
                playback.sync(mini);
            }
        });
        tab(showingNotes);
        if (match >= 0 && !showingNotes) list.setSelectionFromTop(match + 1, ui.dp(12));
        return page;
    }

    private void revealNote(NoteSearch.Hit hit) {
        android.text.style.BackgroundColorSpan mark = new android.text.style.BackgroundColorSpan(ui.cream);
        notes.getText().setSpan(mark, hit.start, hit.end, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        notes.setOnFocusChangeListener((v, focused) -> {
            if (focused) notes.getText().removeSpan(mark);
        });
        // The entire multiline field lives inside the list's header. Scroll
        // the containing row after layout, without focus or an IME request.
        notes.addOnLayoutChangeListener(new View.OnLayoutChangeListener() {
            @Override public void onLayoutChange(View v, int l, int t, int r, int b,
                                                  int oldL, int oldT, int oldR, int oldB) {
                if (notes.getLayout() == null || !notes.isAttachedToWindow()) return;
                notes.removeOnLayoutChangeListener(this);
                int line = notes.getLayout().getLineForOffset(hit.start);
                int y = t + notes.getTotalPaddingTop() + notes.getLayout().getLineTop(line);
                list.post(() -> {
                    if (showingNotes && !notes.hasFocus() && y > list.getHeight() - ui.dp(100))
                        list.setSelectionFromTop(0, list.getHeight() / 3 - y);
                });
            }
        });
    }

    private void tab(boolean showNotes) {
        showingNotes = showNotes;
        if (!showNotes && notes.hasFocus()) {
            host.getSystemService(InputMethodManager.class).hideSoftInputFromWindow(notes.getWindowToken(), 0);
            notes.clearFocus();
        }
        notes.setVisibility(showNotes ? View.VISIBLE : View.GONE);
        tools.setVisibility(showNotes ? View.GONE : View.VISIBLE);
        select(transcriptTab, !showNotes);
        select(notesTab, showNotes);
        notifyDataSetChanged();
    }

    private void select(Button button, boolean selected) {
        button.setSelected(selected);
        button.setBackground(ui.ripple(selected ? ui.surface : 0, 14));
        button.setTextColor(selected ? ui.ink : ui.muted);
    }

    private void more() {
        String pin = journal.pinned(file) ? "Unpin note" : "Pin note";
        boolean offerStyle = largeType && transcript.timed();
        String[] choices = offerStyle
            ? new String[]{"Rename note", pin, "Transcribe again", "Transcript style", "Delete note"}
            : new String[]{"Rename note", pin, "Transcribe again", "Delete note"};
        new AlertDialog.Builder(host).setItems(choices, (d, which) -> {
            if (which == 0) rename();
            else if (which == 1) {
                journal.pin(file);
                host.toast(journal.pinned(file) ? "Pinned to the top of your notebook." : "Note unpinned.");
            }
            else if (which == 2) retry();
            else if (which == 3 && offerStyle) chooseMode();
            else host.confirm("Delete this note, its transcript and recording from Beebo? Shared copies won’t change.",
                "Delete", () -> {
                    playback.pause();
                    if (journal.delete(file)) host.home();
                    else host.toast("Couldn’t delete this recording.");
                });
        }).setNegativeButton("Cancel", null).show();
    }

    private void retry() {
        if (journal.text(file).trim().isEmpty() && !transcript.timed()) host.retry(file);
        else host.confirm(transcript.speakerOptions().isEmpty()
            ? "Replace this transcript and its corrections if speech is found? Your notes stay unchanged."
            : host.getString(R.string.replace_named), "Transcribe", () -> host.retry(file));
    }

    private void refreshMode() {
        mode.setText(transcript.clean ? "Clean  ▾" : "Verbatim  ▾");
        mode.setContentDescription("Transcript style, " + (transcript.clean ? "Clean" : "Verbatim"));
    }

    private void chooseMode() {
        new AlertDialog.Builder(host).setTitle("Transcript style")
            .setSingleChoiceItems(new String[]{"Verbatim · recognized words", "Clean · reduce fillers and add punctuation"},
                transcript.clean ? 1 : 0, (d, choice) -> {
                    if (transcript.clean == (choice == 1) || save(transcript.toggle())) d.dismiss();
                }).setNegativeButton("Cancel", null).show();
    }

    private void rename() {
        LinearLayout box = ui.column(null);
        ui.pad(box, 20, 10);
        EditText text = ui.field(box, journal.title(file), "Voice note", false);
        text.setFilters(new InputFilter[]{new InputFilter.LengthFilter(120)});
        editor = new AlertDialog.Builder(host).setTitle("Rename note").setView(box)
            .setPositiveButton("Save", (d, w) -> {
                pending.clear();
                journal.title(file, text.getText().toString().trim());
                title.setText(journal.title(file));
            }).setNegativeButton("Cancel", (d,w) -> pending.clear()).show();
        text.selectAll();
        focus(text, -1);
    }

    private void showSheet(AlertDialog dialog) {
        sheet = dialog;
        dialog.setOnDismissListener(d -> {
            if (sheet == d) {
                sheet = null;
                picker = null;
            }
        });
    }

    private void nameSpeaker(int index) {
        picker = new SpeakerDialog(host, getItem(index), transcript.speakerOptions(),
            name -> {
                Transcript next = transcript.nameSpeaker(index, name);
                return next == transcript || publish(next, journal.writeSpeakers(file, next));
            });
        showSheet(picker.window());
    }

    private void focus(EditText text, int index) {
        draft = text;
        draftSaved = false;
        text.setSaveEnabled(false);
        editor.setOnCancelListener(dialog -> pending.clear());
        ui.compactButtons(editor);
        Button restore = editor.getButton(AlertDialog.BUTTON_NEUTRAL);
        if (ui.compact() && restore != null && restore.getVisibility() == View.VISIBLE) {
            restore.setText(R.string.restore_compact);
            restore.setContentDescription(host.getString(R.string.restore_description));
        }
        text.addTextChangedListener(new TextWatcher() {
            @Override public void beforeTextChanged(CharSequence s, int a, int b, int c) { }
            @Override public void onTextChanged(CharSequence s, int a, int b, int c) { draftSaved = false; }
            @Override public void afterTextChanged(Editable s) { }
        });
        editing = index;
        text.requestFocus();
        editor.getWindow().setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE
            | android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
    }

    private void edit(int index) {
        Transcript.Cue cue = transcript.cues.get(index);
        LinearLayout box = ui.column(null);
        ui.pad(box, 20, 10);
        String current = cue.words(transcript.clean);
        EditText words = ui.field(box, current, "Type a transcript", true);
        words.setMinLines(3);
        words.setMaxLines(8);
        words.setFilters(new InputFilter[]{new InputFilter.LengthFilter(transcript.timed() ? 4000 : 500000)});
        String label = transcript.timed() ? "Edit at " + Transcript.clock(cue.start) : "Edit transcript";
        AlertDialog.Builder dialog = new AlertDialog.Builder(host).setTitle(label).setView(box)
            .setPositiveButton("Save", null)
            .setNegativeButton("Cancel", (d,w) -> pending.clear());
        boolean restore = cue.correction != null && transcript.timed();
        if (restore) dialog.setNeutralButton("Restore words", null);
        editor = dialog.show();
        editor.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v -> {
            String edited = words.getText().toString();
            if (current.equals(edited)) pending.clear();
            else if (!save(transcript.edit(index, edited))) return;
            editor.dismiss();
        });
        if (restore) editor.getButton(AlertDialog.BUTTON_NEUTRAL).setOnClickListener(v -> {
            if (save(transcript.edit(index, null))) editor.dismiss();
        });
        NoteSearch.Hit selected = new NoteSearch(host.query).find(current);
        words.setSelection(selected == null ? words.length() : selected.start);
        focus(words, index);
    }

    Bundle saved() {
        Bundle state = new Bundle();
        state.putInt("row", list.getFirstVisiblePosition());
        if (list.getChildCount() > 0) state.putInt("offset", list.getChildAt(0).getTop());
        saveDraft();
        if (picker != null) picker.remember(state);
        return state;
    }

    private void saveDraft() {
        if (editor == null || !editor.isShowing() || draft == null || draftSaved) return;
        try {
            pending.save(editing, draft.getSelectionEnd(), draft.getText().toString(),
                journal.title(file), transcript);
            draftSaved = true;
        } catch (java.io.IOException failure) {
            host.toast("Couldn’t keep this draft. Check available storage.");
        }
    }

    void restore(Bundle state) {
        if (state != null) list.setSelectionFromTop(state.getInt("row"), state.getInt("offset"));
        if (state != null && transcript.timed() && state.containsKey("speakerInput") && !pending.exists()) {
            list.post(() -> {
                if (!list.isAttachedToWindow() || sheet != null) return;
                for (int i = 0; i < getCount(); i++) {
                    if (getItem(i).start != state.getInt("speakerAt")) continue;
                    nameSpeaker(i);
                    picker.restore(state.getString("speakerInput", ""));
                    break;
                }
            });
            return;
        }
        if (!pending.exists()) return;
        list.post(() -> {
            if (!list.isAttachedToWindow() || (editor != null && editor.isShowing())) return;
            EditDraft.Value saved = pending.read(journal.title(file), transcript);
            if (saved == null) return;
            if (saved.index < 0) rename();
            else edit(saved.index);
            draft.setText(saved.text);
            draft.setSelection(Math.max(0, Math.min(saved.cursor, draft.length())));
        });
    }

    private boolean save(Transcript next) {
        return publish(next, journal.write(file, next));
    }

    private boolean publish(Transcript next, boolean saved) {
        if (!saved) {
            host.toast(host.getString(R.string.transcript_save_failed));
            return false;
        }
        transcript = next;
        if (mode != null) refreshMode();
        notifyDataSetChanged();
        return true;
    }

    @Override public int getCount() { return showingNotes ? 0 : transcript.cues.size(); }
    @Override public Transcript.Cue getItem(int index) { return transcript.cues.get(index); }
    @Override public long getItemId(int index) { return index; }

    @Override public View getView(int index, View view, ViewGroup parent) {
        Row row = view == null ? new Row() : (Row) view.getTag();
        row.bind(index);
        return row.cell;
    }

    private final class Row {
        final LinearLayout cell = ui.column(null);
        final LinearLayout card;
        final Button time, speaker;
        final TextView words;
        int position;

        Row() {
            cell.setTag(this);
            ui.gap(cell, 8);
            card = ui.column(cell);
            card.setBackground(ui.card(17));
            ui.pad(card, 12, 8);
            LinearLayout row = ui.row(card);
            time = ui.button(row, "", R.drawable.ic_play, ui.cream, ui.accent,
                () -> playback.playFrom(getItem(position).start));
            time.setTextSize(14);
            boolean stacked = ui.compact();
            if (stacked) ui.flex(ui.column(row));
            else ui.gap(row, 6);
            LinearLayout slot = stacked ? ui.row(card) : ui.flex(ui.row(row));
            slot.setGravity(stacked ? Gravity.START : Gravity.CENTER);
            speaker = ui.button(slot, "", 0, 0, ui.muted, () -> nameSpeaker(position));
            speaker.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
            speaker.setMinWidth(ui.dp(48));
            speaker.setMinimumWidth(ui.dp(48));
            speaker.setTextSize(14);
            speaker.setMaxLines(stacked ? 2 : 1);
            speaker.setEllipsize(TextUtils.TruncateAt.END);
            speaker.setCompoundDrawablePadding(ui.dp(5));
            ui.pad(speaker, 6, 8);
            ui.icon(row, "Edit transcript", R.drawable.ic_edit, 0, ui.muted, () -> edit(position));
            words = ui.text(card, "", 17, ui.ink, false);
            ui.pad(words, 5, 8);
            words.setMinHeight(ui.dp(48));
            words.setMaxLines(12);
            words.setEllipsize(TextUtils.TruncateAt.END);
            words.setOnClickListener(v -> edit(position));
            words.setBackground(ui.ripple(0, 8));
        }

        void bind(int index) {
            position = index;
            card.setBackground(index >= match && index < matchEnd ? ui.fill(ui.cream, 17) : ui.card(17));
            Transcript.Cue cue = getItem(index);
            time.setVisibility(transcript.timed() ? View.VISIBLE : View.GONE);
            time.setText(Transcript.clock(cue.start));
            time.setContentDescription("Play from " + Transcript.clock(cue.start));
            speaker.setVisibility(transcript.timed() ? View.VISIBLE : View.GONE);
            if (transcript.timed()) {
                boolean named = cue.speaker != null;
                int color = named ? ui.accent : ui.muted;
                speaker.setText(named ? cue.speaker : host.getString(R.string.speaker));
                speaker.setContentDescription(named
                    ? host.getString(R.string.edit_speaker_at, Transcript.clock(cue.start), cue.speaker)
                    : host.getString(R.string.add_speaker_at, Transcript.clock(cue.start)));
                speaker.setTextColor(color);
                speaker.setCompoundDrawablesRelative(ui.glyph(named ? R.drawable.ic_speaker
                    : R.drawable.ic_add_speaker, color, 19), null, null, null);
            }
            String text = cue.words(transcript.clean);
            NoteSearch.Hit hit = new NoteSearch(host.query).find(text);
            if (hit != null) {
                int from = Transcript.excerptStart(text, hit.start);
                int to = Math.min(text.length(), Math.max(hit.end, from + 640));
                if (to < text.length() && Character.isLowSurrogate(text.charAt(to))) to++;
                // A long untimed correction can exceed the collapsed card by
                // thousands of lines. Open Edit at the same source offset.
                String prefix = from > 0 && hit.start > 100 ? "… " : "";
                if (prefix.isEmpty()) from = 0;
                String excerpt = prefix + text.substring(from, to) + (to < text.length() ? "…" : "");
                android.text.SpannableString marked = new android.text.SpannableString(excerpt);
                int base = prefix.length() - from;
                marked.setSpan(new android.text.style.BackgroundColorSpan(ui.cream), hit.start + base,
                    hit.end + base, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
                marked.setSpan(new android.text.style.StyleSpan(android.graphics.Typeface.BOLD), hit.start + base,
                    hit.end + base, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
                words.setText(marked);
            } else words.setText(text.isEmpty() ? "Tap to add words" : text);
            words.setTextColor(text.isEmpty() ? ui.muted : ui.ink);
        }
    }

    int position() { return playback.position(); }
    boolean notesVisible() { return showingNotes; }
    void pause() { playback.pause(); saveDraft(); }
    void close() {
        pause();
        if (editor != null) editor.dismiss();
        if (sheet != null) sheet.dismiss();
    }
}
