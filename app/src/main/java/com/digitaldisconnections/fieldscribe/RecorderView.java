package com.digitaldisconnections.fieldscribe;

import android.app.AlertDialog;
import android.content.res.ColorStateList;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.view.Gravity;
import android.view.View;
import android.widget.*;

import static com.digitaldisconnections.fieldscribe.Ui.*;

final class RecorderView {
    private final MainActivity host;
    private final VoiceJobs.Job job;
    private final Ui ui;
    private final boolean recording;
    private Button action;
    private Button marker;
    private TextView stage, counter, detail, hint;
    private Meter meter;
    private ProgressBar progress;
    private AlertDialog leave;
    private Boolean wasPaused;
    private int elapsed = -1;

    RecorderView(MainActivity host, VoiceJobs.Job job) {
        this.host = host;
        this.ui = host.ui;
        this.job = job;
        recording = active(job);
    }

    private boolean active(VoiceJobs.Job current) {
        return current.capture != null && current.capture.take.active();
    }

    boolean matches(VoiceJobs.Job current) { return job == current && recording == active(current); }

    ScrollView build() {
        ScrollView page = new ScrollView(host);
        page.setFillViewport(true);
        LinearLayout body = ui.column(null);
        body.setGravity(Gravity.CENTER);
        ui.pad(body, ui.gutter(), 20);
        page.addView(body, -1, -2);

        LinearLayout deck = ui.column(body);
        deck.setBackground(ui.fill(ui.deck, 30));
        ui.pad(deck, 20, 24);
        deck.setGravity(Gravity.CENTER_HORIZONTAL);
        ui.image(deck, R.drawable.mascot, 0, 90);
        ui.gap(deck, 12);
        stage = ui.heading(deck, "", 23, PAPER);
        stage.setGravity(Gravity.CENTER);
        stage.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        counter = ui.text(deck, "", ui.compact() ? 36 : 48, HONEY, true);
        counter.setGravity(Gravity.CENTER);
        counter.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        if (recording) {
            meter = new Meter();
            deck.addView(meter, -1, ui.dp(74));
            hint = ui.text(deck, "", 15, PAPER, false);
            hint.setGravity(Gravity.CENTER);
            hint.setMinHeight(ui.dp(74));
            hint.setVisibility(View.GONE);
            hint.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
            ui.gap(deck, 18);
            Button stop = ui.button(deck, "Finish", R.drawable.ic_stop, HONEY, INK, this::finish);
            stop.setMinHeight(ui.dp(68));
            stop.setTextSize(21);
            stop.setContentDescription("Finish and transcribe");
            ui.gap(deck, 10);
            LinearLayout controls = ui.box(deck, !ui.compact());
            action = ui.button(controls, "Pause", R.drawable.ic_pause, DARK, WHITE, this::toggle);
            ui.gap(controls, 8);
            marker = ui.button(controls, "Mark", R.drawable.ic_marker, DARK, WHITE, () -> {
                int time = job.capture.mark();
                if (time >= 0) host.toast("Marker at " + Transcript.clock(time));
            });
            marker.setContentDescription("Add a marker");
            if (!ui.compact()) { ui.flex(action); ui.flex(marker); }
        } else {
            progress = new ProgressBar(host, null, android.R.attr.progressBarStyleHorizontal);
            progress.setMax(100);
            progress.setProgressTintList(ColorStateList.valueOf(HONEY));
            progress.setProgressBackgroundTintList(ColorStateList.valueOf(DARK));
            progress.setIndeterminateTintList(ColorStateList.valueOf(HONEY));
            deck.addView(progress, -1, ui.dp(32));
            ui.gap(deck, 12);
            action = ui.button(deck, job.count > 1 ? "Cancel remaining" : "Cancel", 0, DARK, WHITE, this::cancel);
        }
        ui.gap(body, 18);
        detail = ui.text(body, "", 15, ui.muted, false);
        detail.setGravity(Gravity.CENTER);
        return page;
    }

    void refresh() {
        if (recording) {
            boolean paused = job.capture.paused();
            marker.setEnabled(!paused && job.capture.take.elapsedMs() > 0);
            marker.setAlpha(marker.isEnabled() ? 1f : .55f);
            if (wasPaused == null || wasPaused != paused) {
                stage.setText(paused ? "Paused" : "Recording");
                action.setText(paused ? "Resume" : "Pause");
                int icon = paused ? R.drawable.ic_play : R.drawable.ic_pause;
                action.setCompoundDrawablesRelative(ui.glyph(icon, WHITE, 20), null, null, null);
                detail.setText(paused ? "Microphone off. Resume or finish this note."
                    : "Keep Beebo open. Recording stops when you leave the app or reach two hours.");
                showHint("");
                wasPaused = paused;
            }
            int seconds = job.capture.take.elapsedMs() / 1000;
            if (elapsed != seconds) {
                elapsed = seconds;
                counter.setText(Transcript.clock(elapsed * 1000));
            }
            if (!paused) {
                meter.push(job.capture.take.readPeak());
                showHint(job.capture.noSound() ? "No sound yet. Check the mic." : "");
            }
        } else {
            boolean canceled = job.signal.isCanceled();
            String file = job.count > 1 ? Math.max(1, job.index) + " of " + job.count + "  ·  " : "";
            String current = canceled ? "Canceling…" : file + job.stage;
            if (!current.contentEquals(stage.getText())) stage.setText(current);
            int percent = job.percent;
            counter.setText(percent < 0 || canceled ? "" : percent + "%");
            progress.setIndeterminate(percent < 0 || canceled);
            if (percent >= 0) progress.setProgress(percent, true);
            action.setEnabled(!canceled);
            String subtitle = job.file != null ? "Your audio is saved. Transcription runs on this device."
                : "Keep Beebo open while it prepares your audio.";
            if (job.count > 1 && job.filename != null) subtitle = job.filename + "\n" + subtitle;
            if (!subtitle.contentEquals(detail.getText())) detail.setText(subtitle);
        }
    }

    private void toggle() {
        if (job != host.jobs.active || !active(job)) return;
        if (job.capture.paused()) {
            try {
                host.jobs.resume();
            } catch (RuntimeException unavailable) {
                resumeFailure(unavailable);
            }
        } else job.capture.pause();
        refresh();
    }

    // Reuse the level display so guidance stays visible beside the timer.
    private void showHint(String message) {
        if (message.contentEquals(hint.getText())) return;
        meter.setVisibility(message.isEmpty() ? View.VISIBLE : View.GONE);
        hint.setVisibility(message.isEmpty() ? View.GONE : View.VISIBLE);
        hint.setText(message);
    }

    // Keep the guidance beside the controls until a manual retry or Finish.
    void resumeFailure(RuntimeException unavailable) {
        showHint(unavailable instanceof Microphone.Blocked
            ? ((Microphone.Blocked) unavailable).resume
            : "Microphone unavailable. Try again or finish the note.");
    }

    private void finish() {
        if (job != host.jobs.active) return;
        host.jobs.stop(Recording.End.MANUAL);
        host.showJob();
    }

    private void cancel() {
        host.jobs.cancel(job);
    }

    void back() {
        if (recording) finish();
        else if (!job.signal.isCanceled()) {
            String title = job.count > 1 || job.file == null ? "Stop importing?" : "Stop transcription?";
            String message = job.count > 1 ? "Completed imports will stay in your notebook."
                : job.file == null ? "The original file won’t change." : "Your audio will stay in your notebook.";
            leave = new AlertDialog.Builder(host).setTitle(title).setMessage(message)
                .setPositiveButton("Stop", (d, w) -> cancel()).setNegativeButton("Keep going", null).show();
        }
    }

    void close() { if (leave != null) leave.dismiss(); }

    private final class Meter extends View {
        private final float[] levels = new float[44];
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);

        Meter() {
            super(host);
            paint.setStrokeCap(Paint.Cap.ROUND);
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        }

        void push(int peak) {
            System.arraycopy(levels, 1, levels, 0, levels.length - 1);
            levels[levels.length - 1] = (float) Math.sqrt(peak / 32768f);
            invalidate();
        }

        @Override protected void onDraw(Canvas canvas) {
            float step = getWidth() / (float) levels.length;
            float center = getHeight() * .5f;
            paint.setStrokeWidth(step * .58f);
            for (int i = 0; i < levels.length; i++) {
                float x = step * (i + .5f);
                float half = Math.max(step * .1f, levels[i] * center * .92f);
                paint.setColor(levels[i] == 0 ? 0xff66636a : HONEY);
                canvas.drawLine(x, center - half, x, center + half, paint);
            }
        }
    }
}
