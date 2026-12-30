package com.digitaldisconnections.fieldscribe;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.res.Configuration;
import android.content.res.ColorStateList;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.inputmethod.EditorInfo;
import android.widget.*;

final class Ui {
    static final int INK = 0xff1d1b22, HONEY = 0xffffc72e, PAPER = 0xfffcfaf5;
    static final int WHITE = 0xffffffff, DARK = 0xff38353e, FOG = 0xffd1cdd5;

    final Activity host;
    final int ink, paper, surface, muted, accent, line, cream, pale, error, errorBg, deck;

    Ui(Activity host) {
        this.host = host;
        int mode = host.getResources().getConfiguration().uiMode;
        boolean night = (mode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        ink = night ? PAPER : INK;
        paper = night ? 0xff131216 : PAPER;
        surface = night ? 0xff242229 : WHITE;
        deck = night ? 0xff27242e : INK;
        muted = night ? 0xffcac6c0 : 0xff68645f;
        accent = night ? 0xffffd66d : 0xff765000;
        line = night ? 0xff454149 : 0xffe4dfd6;
        cream = night ? 0xff493813 : 0xffffefbd;
        pale = night ? 0xff34313c : 0xfff2eee6;
        error = night ? 0xffffb4a7 : 0xffa42e20;
        errorBg = night ? 0xff482122 : 0xffffe6dd;
    }

    int dp(int n) { return Math.round(host.getResources().getDisplayMetrics().density * n); }

    GradientDrawable fill(int color, int radius) {
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(color);
        shape.setCornerRadius(dp(radius));
        return shape;
    }

    GradientDrawable card(int radius) {
        GradientDrawable shape = fill(surface, radius);
        shape.setStroke(dp(1), line);
        return shape;
    }

    Drawable ripple(int color, int radius) {
        return new RippleDrawable(ColorStateList.valueOf(0x30807c74), fill(color, radius), fill(INK, radius));
    }

    void pad(View view, int x, int y) { view.setPadding(dp(x), dp(y), dp(x), dp(y)); }

    void add(LinearLayout parent, View child) {
        if (parent == null) return;
        parent.addView(child, parent.getOrientation() == LinearLayout.HORIZONTAL ? -2 : -1, -2);
    }

    LinearLayout box(LinearLayout parent, boolean row) {
        LinearLayout area = new LinearLayout(host);
        area.setOrientation(row ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
        area.setGravity(Gravity.CENTER_VERTICAL);
        area.setBaselineAligned(false);
        add(parent, area);
        return area;
    }

    LinearLayout row(LinearLayout parent) { return box(parent, true); }
    LinearLayout column(LinearLayout parent) { return box(parent, false); }

    void gap(LinearLayout parent, int size) {
        parent.addView(new Space(host), dp(size), dp(size));
    }

    <T extends View> T flex(T child) {
        child.setLayoutParams(new LinearLayout.LayoutParams(0, -2, 1));
        return child;
    }

    void grow(View child) { child.setLayoutParams(new LinearLayout.LayoutParams(-1, 0, 1)); }

    TextView text(LinearLayout parent, String copy, int size, int color, boolean bold) {
        TextView label = new TextView(host);
        label.setText(copy);
        label.setTextSize(size);
        label.setTextColor(color);
        if (bold) {
            label.setTypeface(Typeface.create(size >= 26 ? "sans-serif-black" : "sans-serif", Typeface.BOLD));
            if (size >= 20) label.setLetterSpacing(-.03f);
        } else {
            label.setLineSpacing(dp(2), 1);
        }
        add(parent, label);
        return label;
    }

    TextView heading(LinearLayout parent, String copy, int size, int color) {
        TextView heading = text(parent, copy, size, color, true);
        heading.setAccessibilityHeading(true);
        return heading;
    }

    Drawable glyph(int res, int color, int size) {
        Drawable icon = host.getDrawable(res).mutate();
        icon.setTint(color);
        icon.setBounds(0, 0, dp(size), dp(size));
        return icon;
    }

    ImageView image(LinearLayout parent, int resource, int color, int size) {
        ImageView view = new ImageView(host);
        view.setImageResource(resource);
        if (color != 0) view.setColorFilter(color);
        view.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        parent.addView(view, dp(size), dp(size));
        return view;
    }

    ImageButton icon(LinearLayout parent, String description, int res, int bg, int fg, Runnable tap) {
        ImageButton control = new ImageButton(host);
        control.setImageDrawable(glyph(res, fg, 24));
        control.setContentDescription(description);
        control.setBackground(ripple(bg, 28));
        control.setOnClickListener(v -> tap.run());
        parent.addView(control, dp(48), dp(48));
        return control;
    }

    Button button(LinearLayout parent, String title, int icon, int bg, int fg, Runnable tap) {
        Button control = new Button(host);
        control.setAllCaps(false);
        control.setText(title);
        control.setTextColor(fg);
        control.setTextSize(16);
        control.setLetterSpacing(0);
        control.setTypeface(Typeface.DEFAULT_BOLD);
        control.setStateListAnimator(null);
        control.setBackground(ripple(bg, 16));
        control.setMinHeight(dp(48));
        control.setMinimumHeight(dp(48));
        control.setMinWidth(0);
        control.setMinimumWidth(0);
        pad(control, 12, 8);
        if (icon != 0) {
            control.setCompoundDrawablesRelative(glyph(icon, fg, 21), null, null, null);
            control.setCompoundDrawablePadding(dp(6));
        }
        control.setOnClickListener(v -> tap.run());
        add(parent, control);
        return control;
    }

    EditText field(LinearLayout parent, String content, String hint, boolean multiline) {
        EditText edit = new EditText(host);
        edit.setHint(hint);
        edit.setTextColor(ink);
        edit.setHintTextColor(muted);
        edit.setTextSize(17);
        edit.setText(content);
        edit.setSingleLine(!multiline);
        edit.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
            | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS | (multiline ? InputType.TYPE_TEXT_FLAG_MULTI_LINE : 0));
        edit.setImeOptions(EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        edit.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        edit.setBackground(card(16));
        edit.setGravity(multiline ? Gravity.TOP | Gravity.START : Gravity.CENTER_VERTICAL);
        edit.setLineSpacing(dp(3), 1f);
        pad(edit, 14, 13);
        add(parent, edit);
        return edit;
    }

    ListView list() {
        ListView list = new ListView(host);
        list.setDivider(null);
        list.setSelector(android.R.color.transparent);
        list.setItemsCanFocus(true);
        list.setClipToPadding(false);
        list.setOverScrollMode(View.OVER_SCROLL_IF_CONTENT_SCROLLS);
        list.setDescendantFocusability(ViewGroup.FOCUS_AFTER_DESCENDANTS);
        return list;
    }

    int gutter() {
        int width = host.getResources().getConfiguration().screenWidthDp;
        return Math.max(width < 370 ? 14 : 20, (width - 680) / 2);
    }

    void compactButtons(AlertDialog dialog) {
        if (!compact()) return;
        // Keep actions reachable above a large on-screen keyboard.
        for (int id : new int[]{AlertDialog.BUTTON_POSITIVE, AlertDialog.BUTTON_NEGATIVE,
                                AlertDialog.BUTTON_NEUTRAL}) {
            Button action = dialog.getButton(id);
            if (action == null || action.getVisibility() != View.VISIBLE) continue;
            action.setAllCaps(false);
            action.setMinWidth(dp(48));
            action.setMinimumWidth(dp(48));
            pad(action, 5, 2);
        }
    }

    boolean compact() {
        return host.getResources().getConfiguration().screenWidthDp
            / host.getResources().getConfiguration().fontScale < 365;
    }
}
