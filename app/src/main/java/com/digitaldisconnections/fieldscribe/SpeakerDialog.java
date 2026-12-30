package com.digitaldisconnections.fieldscribe;

import android.app.AlertDialog;
import android.os.Bundle;
import android.text.Editable;
import android.text.InputType;
import android.text.TextWatcher;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.BaseAdapter;
import android.widget.ListView;
import android.widget.TextView;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;

import java.util.ArrayList;
import java.util.Set;
import java.util.function.Predicate;

/** One passage at a time. Reuse only names still attached to this recording. */
final class SpeakerDialog {
    private final AlertDialog dialog;
    private final Predicate<String> assign;
    private final EditText input;
    private final int start;

    SpeakerDialog(MainActivity host, Transcript.Cue cue, Set<String> names, Predicate<String> assign) {
        this.assign = assign;
        start = cue.start;
        Ui ui = host.ui;
        // Keep the editable field in the initial view hierarchy so Android
        // resizes around the keyboard before the first list row is laid out.
        LinearLayout box = ui.column(null);
        boolean compact = ui.compact();
        ui.pad(box, 20, compact ? 5 : 10);
        input = ui.field(box, cue.speaker, host.getString(R.string.speaker_hint), false);
        if (compact) ui.pad(input, 12, 8);
        input.setMinHeight(ui.dp(48));
        input.setMinimumHeight(ui.dp(48));
        input.setSaveEnabled(false);
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_WORDS
            | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        input.setImeOptions(EditorInfo.IME_ACTION_DONE | EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        input.setSelectAllOnFocus(true);
        ui.gap(box, 6);
        TextView message = ui.text(box, host.getString(R.string.speaker_scope), 14, ui.muted, false);
        message.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        ListView scroll = ui.list();
        ui.add(box, scroll);
        LinearLayout body = ui.column(null);
        if (cue.speaker != null) {
            ui.button(body, host.getString(R.string.speaker_remove), 0, 0, ui.error, () -> choose(null));
        }
        if (!names.isEmpty()) {
            ui.gap(body, 14);
            ui.heading(body, host.getString(R.string.speaker_options), 15, ui.ink);
        }
        // Recycle choices on large panels instead of inflating every name.
        scroll.addHeaderView(body, null, false);
        ArrayList<String> choices = new ArrayList<>(names);
        scroll.setAdapter(new BaseAdapter() {
            @Override public int getCount() { return choices.size(); }
            @Override public String getItem(int position) { return choices.get(position); }
            @Override public long getItemId(int position) { return position; }

            @Override public View getView(int position, View recycled, ViewGroup parent) {
                LinearLayout cell = recycled == null ? ui.column(null) : (LinearLayout) recycled;
                if (recycled == null) {
                    ui.gap(cell, 6);
                    Button button = ui.button(cell, "", 0, 0, ui.ink, () -> choose((String) cell.getTag()));
                    button.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
                    button.setCompoundDrawablePadding(ui.dp(6));
                }
                String name = getItem(position);
                cell.setTag(name);
                Button option = (Button) cell.getChildAt(1);
                boolean selected = name.equals(cue.speaker);
                option.setSelected(selected);
                option.setText(name);
                option.setBackground(ui.ripple(selected ? ui.cream : ui.pale, 16));
                option.setTextColor(selected ? ui.accent : ui.ink);
                option.setCompoundDrawablesRelative(selected ? ui.glyph(R.drawable.ic_speaker, ui.accent, 21)
                    : null, null, null, null);
                return cell;
            }
        });
        String time = Transcript.clock(cue.start);
        String title = host.getString(R.string.speaker_at, time);
        AlertDialog.Builder builder = new AlertDialog.Builder(host).setView(box)
            .setPositiveButton(R.string.speaker_save, null).setNegativeButton(android.R.string.cancel, null);
        if (compact) {
            TextView heading = ui.heading(null, host.getString(R.string.speaker_at_compact, time), 16, ui.ink);
            heading.setContentDescription(title);
            heading.setPadding(ui.dp(20), ui.dp(14), ui.dp(20), ui.dp(4));
            builder.setCustomTitle(heading);
        } else builder.setTitle(title);
        dialog = builder.create();
        // Leave existing choices in view until someone taps the field.
        dialog.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
            | (names.isEmpty() ? WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE
                : WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN));
        if (names.isEmpty()) input.requestFocus();
        // A floating window can retain its pre-keyboard list measurement.
        // Keep the field, validation and actions together while typing. The
        // full list returns when the keyboard closes, including after Back.
        if (names.isEmpty()) scroll.setVisibility(View.GONE);
        else ViewCompat.setOnApplyWindowInsetsListener(box, (v, insets) -> {
            scroll.setVisibility(insets.isVisible(WindowInsetsCompat.Type.ime()) ? View.GONE : View.VISIBLE);
            return insets;
        });
        dialog.show();
        ui.compactButtons(dialog);
        Button save = dialog.getButton(AlertDialog.BUTTON_POSITIVE);
        save.setEnabled(cue.speaker != null);
        save.setOnClickListener(v -> {
            String name = SpeakerName.parse(input.getText().toString());
            if (name != null) choose(name);
        });
        input.setOnEditorActionListener((v, actionId, event) -> {
            if (actionId != EditorInfo.IME_ACTION_DONE) return false;
            if (save.isEnabled()) save.performClick();
            return true;
        });
        input.addTextChangedListener(new TextWatcher() {
            private boolean warning;
            @Override public void beforeTextChanged(CharSequence s, int a, int b, int c) { }
            @Override public void onTextChanged(CharSequence s, int a, int b, int c) { }
            @Override public void afterTextChanged(Editable s) {
                boolean valid = SpeakerName.parse(s.toString()) != null;
                save.setEnabled(valid);
                boolean warn = !valid && s.length() != 0;
                if (warning == warn) return;
                warning = warn;
                message.setText(warn ? R.string.speaker_invalid : R.string.speaker_scope);
                message.setTextColor(warn ? ui.error : ui.muted);
            }
        });
    }

    AlertDialog window() { return dialog; }

    // A configuration change may recreate the dialog while someone is
    // typing. Only the bounded, unsaved field goes into activity state.
    void remember(Bundle state) {
        if (!dialog.isShowing() || input.length() > 256) return;
        state.putInt("speakerAt", start);
        state.putString("speakerInput", input.getText().toString());
    }

    void restore(String text) {
        input.setText(text);
        input.setSelection(input.length());
    }

    private void choose(String name) {
        if (assign.test(name)) dialog.dismiss();
    }
}
