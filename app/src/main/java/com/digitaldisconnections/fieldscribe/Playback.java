package com.digitaldisconnections.fieldscribe;

import android.app.AlertDialog;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.res.ColorStateList;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.media.MediaPlayer;
import android.media.PlaybackParams;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.widget.*;
import androidx.core.content.ContextCompat;

import java.io.File;
import java.io.IOException;
import java.util.Collections;
import java.util.List;

import static com.digitaldisconnections.fieldscribe.Ui.*;

final class Playback {
    private static final float[] RATES = {1f, 1.25f, 1.5f, 2f, .75f};
    private static final String[] LABELS = {"1×", "1.25×", "1.5×", "2×", "0.75×"};
    private final Handler clock = new Handler(Looper.getMainLooper());
    private final MainActivity host;
    private final File file;
    private final Ui ui;
    private final AudioManager audio;
    private final AudioFocusRequest focus;
    private final ImageButton play;
    private final SeekBar slider;
    private final TextView timer;
    private final Button speed;
    private final Button markers;
    private MediaPlayer player;
    private boolean ready, playing, dragging;
    private boolean monitoring;
    private final BroadcastReceiver headphones = new BroadcastReceiver() {
        @Override public void onReceive(Context context, Intent event) {
            if (AudioManager.ACTION_AUDIO_BECOMING_NOISY.equals(event.getAction())) pause();
        }
    };
    private int rate;
    private final AudioAttributes attributes = new AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build();

    static int duration(File file) {
        return (int) Math.max(0, Math.min(Wave.MAX, file.length() - 44) / 32);
    }

    Playback(MainActivity host, File file, LinearLayout panel, int start, boolean largeType) {
        this.host = host;
        this.file = file;
        ui = host.ui;
        audio = host.getSystemService(AudioManager.class);
        focus = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(attributes).setWillPauseWhenDucked(true)
            .setOnAudioFocusChangeListener(change -> { if (change < 0) pause(); }).build();
        LinearLayout card = ui.column(panel);
        card.setBackground(ui.fill(ui.deck, 24));
        ui.pad(card, 12, largeType ? 6 : 10);
        LinearLayout center = ui.box(card, !ui.compact());
        slider = new WaveSeek(host, file);
        center.addView(slider, new LinearLayout.LayoutParams(ui.compact() ? -1 : 0, ui.dp(48), ui.compact() ? 0 : 1));
        slider.setContentDescription("Playback position");
        slider.setMax(duration(file));
        slider.setProgress(start);
        slider.setProgressTintList(ColorStateList.valueOf(HONEY));
        slider.setThumbTintList(ColorStateList.valueOf(HONEY));
        slider.setProgressBackgroundTintList(ColorStateList.valueOf(0xff66636a));
        timer = ui.text(center, "", 13, PAPER, true);
        timer.setGravity(Gravity.CENTER);
        timer.setFontFeatureSettings("tnum");
        ui.pad(timer, 4, 0);
        updateTime();
        slider.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onProgressChanged(SeekBar bar, int ms, boolean user) {
                updateTime();
                if (user && ready) player.seekTo(ms, MediaPlayer.SEEK_CLOSEST);
            }
            @Override public void onStartTrackingTouch(SeekBar bar) { dragging = true; }
            @Override public void onStopTrackingTouch(SeekBar bar) { dragging = false; }
        });
        LinearLayout row = ui.row(card);
        speed = ui.button(row, LABELS[0], 0, DARK, WHITE, this::changeSpeed);
        ui.pad(speed, largeType ? 2 : 6, 6);
        speed.setTextSize(14);
        speed.setMinWidth(ui.dp(50));
        speed.setMaxWidth(ui.dp(75));
        speed.setContentDescription("Playback speed, 1×");
        ui.flex(ui.column(row));
        ui.icon(row, "Back 10 seconds", R.drawable.ic_back10, 0, WHITE, () -> skip(-10000));
        ui.flex(ui.column(row));
        play = ui.icon(row, "Play recording", R.drawable.ic_play, HONEY, INK, this::toggle);
        ui.flex(ui.column(row));
        ui.icon(row, "Forward 10 seconds", R.drawable.ic_forward10, 0, WHITE, () -> skip(10000));
        ui.flex(ui.column(row));
        ui.icon(row, "Add a marker", R.drawable.ic_marker, 0, HONEY, this::addMarker);
        markers = ui.button(card, "", 0, DARK, WHITE, this::showMarkers);
        ((LinearLayout.LayoutParams) markers.getLayoutParams()).topMargin = ui.dp(4);
        refreshMarkers();
    }

    private void skip(int delta) {
        slider.setProgress(Math.max(0, Math.min(position() + delta, slider.getMax())));
        if (ready) player.seekTo(position(), MediaPlayer.SEEK_CLOSEST);
    }

    private void refreshMarkers() {
        int size = host.journal.markers(file).size();
        markers.setVisibility(size == 0 ? android.view.View.GONE : android.view.View.VISIBLE);
        markers.setText(size == 1 ? "1 marker" : size + " markers");
    }

    private void addMarker() {
        List<Integer> points = host.journal.markers(file);
        int at = position();
        if (at >= slider.getMax()) return;
        for (int point : points) {
            if (Math.abs(point - at) < 500) {
                host.toast("There’s already a marker here.");
                return;
            }
        }
        points.add(at);
        Collections.sort(points);
        host.journal.markers(file, points);
        refreshMarkers();
        host.toast("Marker at " + Transcript.clock(at));
    }

    private void showMarkers() {
        List<Integer> points = host.journal.markers(file);
        String[] labels = new String[points.size()];
        for (int i = 0; i < points.size(); i++)
            labels[i] = Transcript.clock(points.get(i)) + "    Marker " + (i + 1);
        new AlertDialog.Builder(host).setTitle("Play from a marker")
            .setItems(labels, (d, i) -> playFrom(points.get(i)))
            .setNeutralButton("Remove…", (d, w) ->
                new AlertDialog.Builder(host).setTitle("Remove a marker")
                    .setItems(labels, (dialog, index) -> {
                        points.remove(index);
                        host.journal.markers(file, points);
                        refreshMarkers();
                    }).setNegativeButton("Cancel", null).show())
            .setNegativeButton("Cancel", null).show();
    }

    private void updateTime() {
        timer.setText(host.getString(R.string.playback_time,
            Transcript.clock(position()), Transcript.clock(slider.getMax() + 500)));
    }

    int position() { return slider.getProgress(); }

    private void changeSpeed() {
        rate = (rate + 1) % RATES.length;
        speed.setText(LABELS[rate]);
        speed.setContentDescription("Playback speed, " + LABELS[rate]);
        if (playing) applyRate();
    }

    private void applyRate() {
        try {
            player.setPlaybackParams(new PlaybackParams().setSpeed(RATES[rate]).setPitch(1f));
        } catch (RuntimeException unsupported) {
            rate = 0;
            speed.setText(LABELS[0]);
            speed.setContentDescription("Playback speed, " + LABELS[0]);
            host.toast("This device doesn’t support that playback speed.");
        }
    }

    void toggle() {
        if (playing || (player != null && !ready)) pause();
        else playFrom(position() >= slider.getMax() ? 0 : position());
    }

    void playFrom(int ms) {
        slider.setProgress(ms);
        if (ready) { start(); return; }
        if (player != null) return;
        try {
            MediaPlayer current = new MediaPlayer();
            player = current;
            current.setAudioAttributes(attributes);
            current.setDataSource(file.getPath());
            current.setOnErrorListener((failed, what, extra) -> {
                if (failed == player) error();
                return true;
            });
            current.setOnPreparedListener(prepared -> {
                if (prepared != player) return;
                ready = true;
                slider.setMax(prepared.getDuration());
                start();
            });
            current.setOnCompletionListener(done -> {
                if (done != player) return;
                pause();
                slider.setProgress(0);
            });
            current.prepareAsync();
            showPlaying(true);
        } catch (RuntimeException | IOException failure) { error(); }
    }

    private void start() {
        try {
            if (!playing && audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
                pause();
                host.toast("Audio is in use. Try again in a moment.");
                return;
            }
            if (!monitoring) {
                ContextCompat.registerReceiver(host, headphones,
                    new IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY), ContextCompat.RECEIVER_NOT_EXPORTED);
                monitoring = true;
            }
            player.seekTo(position(), MediaPlayer.SEEK_CLOSEST);
            player.start();
            playing = true;
            applyRate();
            showPlaying(true);
            clock.removeCallbacksAndMessages(null);
            clock.postDelayed(this::tick, 180);
        } catch (RuntimeException failure) { error(); }
    }

    private void tick() {
        if (!playing) return;
        try {
            if (!dragging) slider.setProgress(player.getCurrentPosition());
            clock.postDelayed(this::tick, 180);
        } catch (RuntimeException failure) { error(); }
    }

    private ImageButton mini;
    void sync(ImageButton mini) {
        if (this.mini == mini) return;
        this.mini = mini;
        showPlaying(playing);
    }

    private void showPlaying(boolean active) {
        if (mini != null) {
            mini.setImageDrawable(ui.glyph(active ? R.drawable.ic_pause : R.drawable.ic_play, INK, 24));
            mini.setContentDescription(active ? "Pause recording" : "Play recording");
        }
        play.setImageDrawable(ui.glyph(active ? R.drawable.ic_pause : R.drawable.ic_play, INK, 24));
        play.setContentDescription(active ? "Pause recording" : "Play recording");
    }

    private void error() {
        pause();
        host.toast("Couldn’t play this recording.");
    }

    void pause() {
        clock.removeCallbacksAndMessages(null);
        if (monitoring) {
            host.unregisterReceiver(headphones);
            monitoring = false;
        }
        if (player != null) {
            player.release();
            player = null;
            audio.abandonAudioFocusRequest(focus);
        }
        playing = ready = dragging = false;
        showPlaying(false);
    }
}
