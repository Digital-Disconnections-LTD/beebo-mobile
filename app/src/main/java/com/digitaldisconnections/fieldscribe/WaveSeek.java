package com.digitaldisconnections.fieldscribe;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.widget.SeekBar;

import java.io.BufferedInputStream;
import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

/** The native, keyboard-accessible seek bar remains usable throughout loading. */
@android.annotation.SuppressLint("ViewConstructor") // Built with a private recording, never inflated from XML.
final class WaveSeek extends SeekBar {
    private static final ExecutorService WORKER = Executors.newSingleThreadExecutor();
    private final File file;
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private Future<?> request;
    private float[] peaks;

    WaveSeek(Context context, File file) {
        super(context);
        this.file = file;
        paint.setStrokeCap(Paint.Cap.ROUND);
    }

    @Override protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        if (peaks != null) return;
        request = WORKER.submit(() -> {
            try (DataInputStream input = new DataInputStream(
                    new BufferedInputStream(new FileInputStream(file)))) {
                float[] data = new PeakEnvelope(input, 68).levels;
                if (!Thread.currentThread().isInterrupted()) post(() -> {
                    peaks = data;
                    getProgressDrawable().setAlpha(0);
                    invalidate();
                });
            } catch (IOException ignored) {
                // A missing, unreadable or detached waveform keeps the regular track.
            }
        });
    }

    @Override protected void onDetachedFromWindow() {
        if (request != null) request.cancel(true);
        request = null;
        super.onDetachedFromWindow();
    }

    @Override protected void onDraw(Canvas canvas) {
        if (peaks != null) {
            int left = getPaddingLeft(), right = getWidth() - getPaddingRight();
            float step = (right - left) / (float) peaks.length;
            float center = getHeight() * .5f;
            float played = getProgress() / (float) Math.max(1, getMax());
            boolean rtl = getLayoutDirection() == LAYOUT_DIRECTION_RTL;
            paint.setStrokeWidth(Math.max(1, step * .62f));
            for (int i = 0; i < peaks.length; i++) {
                float offset = (i + .5f) * step;
                float x = rtl ? right - offset : left + offset;
                float h = Math.max(.2f, peaks[i] * center * .72f);
                paint.setColor(i + .5f <= peaks.length * played ? Ui.HONEY : 0xffb4afbc);
                canvas.drawLine(x, center - h, x, center + h, paint);
            }
        }
        super.onDraw(canvas);
    }
}
