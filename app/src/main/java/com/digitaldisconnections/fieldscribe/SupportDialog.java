package com.digitaldisconnections.fieldscribe;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.SharedPreferences;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.view.View;
import android.view.ViewTreeObserver;
import android.view.WindowManager;
import java.util.function.BooleanSupplier;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

final class SupportDialog {
    private static final SupportSchedule schedule = new SupportSchedule();
    private static final String KEY = "prompt";
    private final MainActivity host;
    private final SharedPreferences prefs;
    private final int surface, ink, accent, contrast;
    private AlertDialog dialog;

    SupportDialog(MainActivity host, int surface, int ink, int accent, int contrast) {
        this.host = host;
        this.surface = surface;
        this.ink = ink;
        this.accent = accent;
        this.contrast = contrast;
        // Preserve completed reminders, dates and opt-outs across app upgrades.
        prefs = host.getSharedPreferences("coffee", Activity.MODE_PRIVATE);
    }

    private BooleanSupplier home;
    private boolean resumed;
    private Runnable cancelFrame;

    void prepare(BooleanSupplier home) {
        this.home = home;
    }

    private boolean active() {
        return resumed && !host.isFinishing() && !host.isDestroyed();
    }

    void resume() {
        resumed = true;
        homeReady();
    }

    void userAction() {
        if (dialog != null) return;
        schedule.userAction();
        dismiss();
    }

    void homeReady() {
        if (dialog != null || cancelFrame != null || !schedule.canArm(active(), home.getAsBoolean())) return;
        afterFocusedDraw(host.getWindow().getDecorView(), () -> {
            long state = prefs.getLong(KEY, SupportSchedule.NEW);
            switch (schedule.home(home.getAsBoolean(), state, System.currentTimeMillis())) {
                case MARK_OPENED: save(SupportSchedule.OPENED); break;
                case SHOW: show(true, state); break;
                default: break;
            }
        });
    }

    void pause() {
        resumed = false;
        dismiss();
    }

    // Window attachment and Dialog.show() both precede the first visible frame.
    private void afterFocusedDraw(View view, Runnable action) {
        class Frame implements ViewTreeObserver.OnWindowFocusChangeListener,
                ViewTreeObserver.OnDrawListener, Runnable {
            boolean posted, cancelled;

            public void onWindowFocusChanged(boolean focused) {
                if (focused) view.invalidate();
            }

            public void onDraw() {
                if (posted || !view.hasWindowFocus()) return;
                posted = true;
                view.post(this);
            }

            void cancel() {
                cancelled = true;
                ViewTreeObserver tree = view.getViewTreeObserver();
                if (tree.isAlive()) {
                    tree.removeOnDrawListener(this);
                    tree.removeOnWindowFocusChangeListener(this);
                }
            }

            public void run() {
                if (cancelled) return;
                if (active() && view.isAttachedToWindow() && !view.hasWindowFocus()) {
                    // A transient focus loss after draw must not spend the visit.
                    posted = false;
                    return;
                }
                cancel();
                cancelFrame = null;
                if (active() && view.isAttachedToWindow() && view.isShown()
                        && view.getWindowVisibility() == View.VISIBLE && view.hasWindowFocus()) {
                    action.run();
                }
            }
        }
        Frame frame = new Frame();
        cancelFrame = frame::cancel;
        view.getViewTreeObserver().addOnWindowFocusChangeListener(frame);
        view.getViewTreeObserver().addOnDrawListener(frame);
        view.invalidate();
    }

    private void save(long state) {
        prefs.edit().putLong(KEY, state).apply();
    }

    void dismiss() {
        if (cancelFrame != null) cancelFrame.run();
        cancelFrame = null;
        AlertDialog old = dialog;
        dialog = null;
        if (old != null) old.dismiss();
    }

    private int dp(int size) {
        return Math.round(size * host.getResources().getDisplayMetrics().density);
    }

    private void action(LinearLayout box, int title, boolean primary, Runnable run) {
        Button button = new Button(host);
        button.setText(title);
        button.setAllCaps(false);
        button.setTextSize(16);
        button.setTextColor(primary ? contrast : ink);
        GradientDrawable background = new GradientDrawable();
        background.setColor(primary ? accent : surface);
        background.setCornerRadius(dp(16));
        button.setStateListAnimator(null);
        button.setBackground(new android.graphics.drawable.RippleDrawable(
            android.content.res.ColorStateList.valueOf(0x40808080), background, null));
        button.setMinHeight(dp(52));
        button.setPadding(dp(10), dp(10), dp(10), dp(10));
        button.setOnClickListener(v -> {
            if (!active() || !v.hasWindowFocus() || dialog == null || !dialog.isShowing()) return;
            dismiss();
            run.run();
        });
        box.addView(button, -1, -2);
    }

    void showAbout() {
        userAction();
        show(false, SupportSchedule.NEW);
    }

    private void show(boolean automatic, long expected) {
        if (!active()) return;
        dismiss();
        ScrollView scroll = new ScrollView(host);
        LinearLayout box = new LinearLayout(host);
        box.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable panel = new GradientDrawable();
        panel.setColor(surface);
        panel.setCornerRadius(dp(22));
        scroll.setBackground(panel);
        scroll.setClipToOutline(true);
        box.setPadding(dp(22), dp(24), dp(22), dp(12));
        scroll.addView(box);
        if (!automatic) {
            TextView about = new TextView(host);
            about.setText(R.string.about_title);
            about.setAccessibilityHeading(true);
            about.setTextColor(ink);
            about.setTypeface(Typeface.DEFAULT_BOLD);
            about.setTextSize(25);
            about.setPadding(0, 0, 0, dp(16));
            box.addView(about);
        }
        TextView title = new TextView(host);
        title.setText(R.string.hackpgh_title);
        title.setAccessibilityHeading(true);
        title.setTextColor(ink);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.setTextSize(automatic ? 25 : 19);
        box.addView(title);
        TextView detail = new TextView(host);
        detail.setText(R.string.hackpgh_body);
        detail.setTextColor(ink);
        detail.setTextSize(16);
        detail.setPadding(0, dp(12), 0, dp(22));
        box.addView(detail);
        action(box, R.string.hackpgh_donate, true, () -> host.openPage(R.string.hackpgh_url));
        if (automatic) {
            action(box, R.string.reminder_later, false, () -> {});
        } else {
            action(box, R.string.project_source, false, () -> host.openPage(R.string.project_url));
            action(box, R.string.privacy_policy, false, () -> host.help(true));
            action(box, R.string.app_support, false, () -> host.help(false));
            action(box, R.string.credits, false, host::credits);
        }
        if (automatic && SupportSchedule.isFinalReminder(expected)) {
            action(box, R.string.reminder_stop, false, () -> save(SupportSchedule.DONE));
        }
        if (!automatic) action(box, R.string.about_close, false, () -> {});
        dialog = new AlertDialog.Builder(host).setView(scroll).create();
        dialog.getWindow().setBackgroundDrawableResource(android.R.color.transparent);
        AlertDialog shown = dialog;
        shown.setOnDismissListener(d -> {
            if (dialog == shown) dismiss();
        });
        try {
            shown.show();
        } catch (WindowManager.BadTokenException ignored) {
            dialog = null;
            return;
        }
        if (automatic) {
            afterFocusedDraw(shown.getWindow().getDecorView(), () -> {
                long current = prefs.getLong(KEY, SupportSchedule.NEW);
                boolean visible = dialog == shown && shown.isShowing() && home.getAsBoolean();
                long next = SupportSchedule.presented(visible, expected, current, System.currentTimeMillis());
                if (next != current) save(next);
            });
        }
    }
}
