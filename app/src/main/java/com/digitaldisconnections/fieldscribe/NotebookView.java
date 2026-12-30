package com.digitaldisconnections.fieldscribe;

import android.text.Editable;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.style.BackgroundColorSpan;
import android.text.InputFilter;
import android.text.TextUtils;
import android.text.TextWatcher;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;

import java.io.File;
import java.text.SimpleDateFormat;
import java.util.List;
import java.util.Locale;

import static com.digitaldisconnections.fieldscribe.Ui.*;

final class NotebookView extends BaseAdapter {
    private final MainActivity host;
    private final Journal journal;
    private final Ui ui;
    private List<File> entries;
    private LinearLayout footer, search;
    private ListView list;
    private TextView count;
    private ImageButton clear;
    private Button select, save;

    NotebookView(MainActivity host) {
        this.host = host;
        ui = host.ui;
        journal = host.journal;
    }

    ListView build() {
        list = ui.list();
        int edge = ui.gutter();
        list.setPadding(ui.dp(edge), 0, ui.dp(edge), ui.dp(24));
        LinearLayout header = ui.column(null);
        ui.gap(header, 18);
        if (host.selection == null) {
            notebookActions(header);
            ui.gap(header, 16);
        }
        TextView label = ui.heading(null, host.selection == null ? "Notebook" : "Select transcripts", 27, ui.ink);
        LinearLayout tools = ui.row(null);
        count = ui.flex(ui.text(tools, "", 14, ui.muted, true));
        ui.gap(tools, 6);
        select = ui.button(tools, "Select", 0, 0, ui.accent, () -> host.select(null));
        ui.add(header, fitPair(label, tools, false, 10));
        if (host.selection != null) {
            ui.gap(header, 6);
            ui.text(header, "Save titles and transcripts in the order you pick them. Notes and audio stay private.",
                15, ui.muted, false);
        }
        ui.gap(header, 10);
        return notebookList(header);
    }

    // Measure both children without wrapping. The action buttons need equal
    // widths. The heading leaves the tools their natural width as counts change.
    private LinearLayout fitPair(View first, View last, boolean equal, int spacing) {
        int gap = ui.dp(spacing);
        LinearLayout pair = new LinearLayout(host) {
            @Override protected void onMeasure(int width, int height) {
                int free = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED);
                first.measure(free, free);
                last.measure(free, free);
                int a = first.getMeasuredWidth(), b = last.getMeasuredWidth();
                int needed = gap + (equal ? 2 * Math.max(a, b) : a + b);
                // The deck probes its button row before assigning either half.
                // Report the natural size without toggling the nested orientation.
                if (MeasureSpec.getMode(width) == MeasureSpec.UNSPECIFIED) {
                    setMeasuredDimension(needed, Math.max(first.getMeasuredHeight(), last.getMeasuredHeight()));
                    return;
                }
                boolean across = needed <= MeasureSpec.getSize(width);
                setOrientation(across ? HORIZONTAL : VERTICAL);
                LayoutParams leading = (LayoutParams) first.getLayoutParams();
                LayoutParams trailing = (LayoutParams) last.getLayoutParams();
                leading.width = across ? 0 : LayoutParams.MATCH_PARENT;
                leading.weight = across ? 1 : 0;
                trailing.width = across && !equal ? LayoutParams.WRAP_CONTENT : leading.width;
                trailing.weight = equal ? leading.weight : 0;
                super.onMeasure(width, height);
            }
        };
        pair.setGravity(Gravity.CENTER_VERTICAL);
        pair.setBaselineAligned(false);
        pair.addView(first);
        pair.addView(new Space(host), gap, equal ? gap : 0);
        pair.addView(last);
        return pair;
    }

    void selectionBar(LinearLayout body) {
        LinearLayout controls = ui.row(body);
        controls.setBackgroundColor(ui.surface);
        ui.pad(controls, ui.gutter(), 10);
        ui.button(controls, "Done", 0, 0, ui.accent, host::doneSelecting);
        ui.gap(controls, 12);
        save = ui.flex(ui.button(controls, "", 0, HONEY, INK,
            () -> host.save("COMBINED", "text/plain", "Beebo transcripts.txt")));
        save.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        updateSelection();
    }

    private void updateSelection() {
        int size = host.selection.size();
        save.setText(size == 0 ? "Save .txt" : "Save " + size + " (.txt)");
        save.setContentDescription("Save " + size + (size == 1 ? " transcript" : " transcripts") + " to one text file");
        save.setEnabled(size > 0);
        save.setAlpha(size == 0 ? .55f : 1f);
        notifyDataSetChanged();
    }

    private void notebookActions(LinearLayout header) {
        LinearLayout deck = ui.column(header);
        deck.setBackground(ui.fill(ui.deck, 30));
        ui.pad(deck, 18, 18);
        LinearLayout brand = ui.row(null);
        LinearLayout title = ui.flex(ui.column(brand));
        int size = ui.compact() ? 36 : 40;
        TextView wordmark = ui.heading(title, "Beebo", size, PAPER);
        wordmark.setMaxLines(1);
        wordmark.setAutoSizeTextTypeUniformWithConfiguration(20, size, 1, TypedValue.COMPLEX_UNIT_SP);
        String oneLine = "Offline · English";
        TextView mode = ui.text(title, oneLine, 14, FOG, false);
        mode.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> {
            String copy = mode.getPaint().measureText(oneLine) <= r - l ? oneLine : "Offline\nEnglish";
            if (!TextUtils.equals(copy, mode.getText())) mode.setText(copy);
        });
        ImageView mascot = ui.image(brand, R.drawable.mascot, 0, ui.compact() ? 72 : 98);
        mascot.setBackground(ui.fill(HONEY, 50));
        LinearLayout.LayoutParams info = new LinearLayout.LayoutParams(ui.dp(48), ui.dp(48));
        info.gravity = Gravity.TOP;
        ui.icon(brand, host.getString(R.string.info_description), R.drawable.ic_about, 0, FOG, host::info)
            .setLayoutParams(info);
        Button record = ui.button(null, "Record", R.drawable.ic_mic, HONEY, INK, host::begin);
        record.setMinHeight(ui.dp(62));
        record.setTextSize(18);
        Button add = ui.button(null, "Import", R.drawable.ic_upload, DARK, WHITE, host::chooseAudio);
        add.setMinHeight(ui.dp(62));
        add.setTextSize(18);
        LinearLayout actions = fitPair(record, add, true, 10);
        ui.add(deck, fitPair(brand, actions, true, 16));

        ImportBatch pending = host.jobs.pending;
        if (pending != null && !pending.finished()) {
            ui.gap(header, 14);
            LinearLayout receipt = ui.column(header);
            receipt.setBackground(ui.card(18));
            ui.pad(receipt, 16, 14);
            ui.heading(receipt, pending.needsFile ? "Choose the file again" : "Import paused", 19, ui.ink);
            ui.gap(receipt, 5);
            ui.text(receipt, (pending.index + 1) + " of " + pending.items.size() + "  ·  " + pending.display(),
                15, ui.muted, false);
            if (pending.needsFile)
                ui.text(receipt, pending.changed ? "The audio changed. Choose the original file or skip it."
                    : pending.current().digest == null
                        ? "Beebo couldn’t finish checking this file. Choose it again to confirm its contents."
                        : "Beebo needs access to this file to continue.", 15, pending.changed ? ui.error : ui.muted, false);
            else if (pending.normalized)
                ui.text(receipt, "Your audio is saved. Resume to finish transcription.", 15, ui.muted, false);
            ui.gap(receipt, 12);
            ui.button(receipt, pending.needsFile ? "Choose file" : "Resume import", 0, HONEY, INK, () -> {
                if (pending.needsFile) host.chooseAudio(true);
                else host.resumeImport(null, false);
            });
            if (pending.needsFile)
                ui.button(receipt, "Skip this file", 0, 0, ui.accent, () -> host.resumeImport(null, true));
            ui.button(receipt, "Stop import", 0, 0, ui.error, () ->
                host.confirm("Stop this import? Recordings already saved will stay in your notebook.", "Stop", () -> {
                    host.jobs.stopImport();
                    host.showJob();
                }));
        }
        if (host.jobs.error != null || host.jobs.summary != null) {
            boolean success = host.jobs.error == null;
            ui.gap(header, 14);
            LinearLayout error = ui.column(header);
            error.setBackground(ui.fill(success ? ui.cream : ui.errorBg, 18));
            ui.pad(error, 14, 12);
            ui.text(error, success ? host.jobs.summary : host.jobs.error, 16, success ? ui.accent : ui.error, true)
                .setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
            if (MainActivity.GUIDANCE.equals(host.jobs.error))
                ui.button(error, "Open app settings", 0, ui.surface, ui.ink, host::permissions);
            ui.button(error, "Dismiss", 0, 0, ui.ink, () -> { host.jobs.error = host.jobs.summary = null; host.home(); });
        }
    }

    private ListView notebookList(LinearLayout header) {
        search = ui.row(header);
        search.setBackground(ui.card(16));
        ui.gap(search, 14);
        ui.image(search, R.drawable.ic_search, ui.muted, 21);
        String hint = ui.compact() ? "Search notes" : "Search notes and transcripts";
        EditText field = ui.flex(ui.field(search, host.query, hint, false));
        field.setTextSize(16);
        field.setBackground(null);
        field.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        field.setImeOptions(EditorInfo.IME_ACTION_SEARCH | EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        field.setFilters(new InputFilter[]{new InputFilter.LengthFilter(200)});
        field.setOnEditorActionListener((v, action, event) -> {
            host.getSystemService(InputMethodManager.class).hideSoftInputFromWindow(v.getWindowToken(), 0);
            return true;
        });
        clear = ui.icon(search, "Clear search", R.drawable.ic_clear, 0, ui.ink, () -> field.setText(""));
        field.addTextChangedListener(new TextWatcher() {
            @Override public void beforeTextChanged(CharSequence s, int start, int count, int after) { }
            @Override public void onTextChanged(CharSequence s, int start, int before, int count) { }
            @Override public void afterTextChanged(Editable s) {
                host.query = s.toString();
                refresh();
            }
        });
        ui.gap(header, 4);
        list.addHeaderView(header, null, false);
        footer = ui.column(null);
        list.addFooterView(footer, null, false);
        refresh();
        list.setAdapter(this);
        return list;
    }

    private void refresh() {
        entries = journal.search(host.query);
        search.setVisibility(host.query.isEmpty() && entries.isEmpty() ? View.GONE : View.VISIBLE);
        int size = getCount();
        count.setText(size == 1 ? "1 note" : size + " notes");
        select.setVisibility(host.selection == null && (size > 1 || !host.query.isEmpty()) ? View.VISIBLE : View.GONE);
        clear.setVisibility(host.query.isEmpty() ? View.GONE : View.VISIBLE);
        footer.removeAllViews();
        if (entries.isEmpty()) {
            ui.gap(footer, 4);
            LinearLayout empty = ui.column(footer);
            ui.pad(empty, 20, 22);
            empty.setBackground(ui.card(24));
            boolean searching = !host.query.trim().isEmpty();
            ui.heading(empty, searching ? "No matching notes" : "Community garden", 22, ui.ink);
            ui.gap(empty, 6);
            ui.text(empty, searching ? "Try a different word or clear the search."
                : "Try offline transcription with a short sample recording.", 16, ui.muted, false);
            if (!searching) {
                ui.gap(empty, 18);
                LinearLayout preview = ui.row(empty);
                SampleWave waveform = new SampleWave(ui);
                preview.addView(waveform, new LinearLayout.LayoutParams(0, ui.dp(48), 1));
                ui.gap(preview, 14);
                ui.text(preview, waveform.duration(), 14, ui.accent, true);
                ui.gap(empty, 18);
                ui.button(empty, "Try a sample", 0, ui.ink, ui.surface, host::sample);
                ui.gap(footer, 16);
                ui.text(footer, host.getString(R.string.first_import, host.getString(R.string.import_guide)),
                    15, ui.muted, false).setGravity(Gravity.CENTER);
            }
        }
        notifyDataSetChanged();
    }

    private CharSequence excerpt(String words) {
        NoteSearch.Hit hit = new NoteSearch(host.query).find(words);
        if (hit == null) return words.substring(0, Math.min(300, words.length()));
        int from = Transcript.excerptStart(words, hit.start);
        int to = Math.min(words.length(), from + 300);
        String snippet = words.substring(from, to).replace('\n', ' ').replace('\r', ' ');
        SpannableString highlight = new SpannableString(snippet);
        highlight.setSpan(new BackgroundColorSpan(ui.cream), hit.start - from, Math.min(hit.end, to) - from,
            Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        return highlight;
    }

    @Override public int getCount() { return entries.size(); }
    @Override public File getItem(int index) { return entries.get(index); }
    @Override public long getItemId(int index) { return index; }

    @Override public View getView(int index, View view, ViewGroup parent) {
        File file = getItem(index);
        Row row = view == null ? new Row() : (Row) view.getTag();
        row.bind(file);
        return row.outer;
    }

    private final class Row {
        final LinearLayout outer = ui.column(null);
        final LinearLayout area;
        final TextView title, date, preview, warning, duration;
        TextView order;

        Row() {
            outer.setTag(this);
            ui.gap(outer, 12);
            area = ui.column(outer);
            area.setBackground(ui.card(20));
            area.setForeground(ui.ripple(0, 20));
            ui.pad(area, 17, 16);
            LinearLayout line = ui.row(area);
            title = ui.flex(ui.text(line, "", 19, ui.ink, true));
            title.setMaxLines(2);
            title.setEllipsize(TextUtils.TruncateAt.END);
            ui.gap(line, 10);
            if (host.selection == null) ui.image(line, R.drawable.ic_next, ui.muted, 19);
            else {
                order = ui.text(line, "", 15, ui.ink, true);
                order.setMinWidth(ui.dp(32));
                order.setMinHeight(ui.dp(32));
                order.setGravity(Gravity.CENTER);
                ui.pad(order, 6, 3);
            }
            ui.gap(area, 6);
            preview = ui.text(area, "", 15, ui.muted, false);
            preview.setMaxLines(2);
            preview.setEllipsize(TextUtils.TruncateAt.END);
            warning = ui.text(area, "", 14, ui.error, true);
            ui.gap(area, 12);
            LinearLayout footer = ui.row(area);
            date = ui.flex(ui.text(footer, "", 13, ui.muted, false));
            duration = ui.text(footer, "", 13, ui.accent, true);
            duration.setBackground(ui.fill(ui.cream, 14));
            duration.setCompoundDrawablesRelative(ui.glyph(R.drawable.ic_wave, ui.accent, 16), null, null, null);
            duration.setCompoundDrawablePadding(ui.dp(5));
            ui.pad(duration, 9, 4);
        }

        void bind(File file) {
            title.setText(journal.title(file));
            String words = journal.text(file);
            NoteSearch search = new NoteSearch(host.query);
            int match = -1;
            Transcript transcript = null;
            if (search.find(words) != null) {
                transcript = journal.read(file);
                match = transcript.firstMatch(host.query);
            } else if (search.find(journal.notes(file)) != null) words = journal.notes(file);
            if (words.trim().isEmpty()) words = journal.notes(file);
            preview.setText(words.trim().isEmpty() ? "Play or add notes" : excerpt(words));
            String issue = Recording.notice(file);
            if (issue.isEmpty()) issue = journal.status(file);
            warning.setText(issue);
            warning.setVisibility(issue.isEmpty() ? View.GONE : View.VISIBLE);
            String stamp = new SimpleDateFormat(ui.compact() ? "MMM d, yyyy" : "MMM d, yyyy  ·  h:mm a",
                Locale.getDefault()).format(file.lastModified());
            date.setText(journal.pinned(file) ? (ui.compact() ? "Pinned\n" : "Pinned  ·  ") + stamp : stamp);
            date.setTextColor(journal.pinned(file) ? ui.accent : ui.muted);
            duration.setText(match >= 0 ? "At " + Transcript.clock(transcript.cues.get(match).start)
                : Transcript.clock(Playback.duration(file) + 500));
            if (host.selection == null) {
                area.setOnClickListener(v -> {
                    host.rememberNotebook(list);
                    host.open(file);
                });
                area.setOnLongClickListener(v -> {
                    host.rememberNotebook(list);
                    host.select(file);
                    return true;
                });
            } else {
                int n = host.selection.order(file);
                boolean selected = n > 0;
                boolean eligible = !journal.text(file).trim().isEmpty();
                order.setText(selected ? String.valueOf(n) : eligible ? "+" : "–");
                order.setTextColor(selected ? INK : ui.muted);
                order.setContentDescription(selected ? "Selection " + n : eligible ? "Select transcript" : "No transcript");
                order.setBackground(selected ? ui.fill(HONEY, 24) : ui.card(24));
                area.setSelected(selected);
                area.setBackground(selected ? ui.fill(ui.cream, 20) : ui.card(20));
                area.setAlpha(eligible ? 1f : .7f);
                area.setOnClickListener(v -> {
                    if (host.selection.toggle(file, journal)) updateSelection();
                    else host.toast("Transcribe this recording before selecting it.");
                });
            }
            area.setFocusable(true);
        }
    }
}
