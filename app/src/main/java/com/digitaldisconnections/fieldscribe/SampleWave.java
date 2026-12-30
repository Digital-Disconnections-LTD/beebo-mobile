package com.digitaldisconnections.fieldscribe;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.view.View;

import java.io.BufferedInputStream;
import java.io.DataInputStream;
import java.io.IOException;

/** Peak envelope of the same six-second synthetic recording the sample button imports. */
@android.annotation.SuppressLint("ViewConstructor") // Built with a current Beebo palette, never inflated from XML.
final class SampleWave extends View {
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private float[] peaks = new float[0];
    private int duration;

    SampleWave(Ui ui) {
        super(ui.host);
        Context context = ui.host;
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        paint.setStrokeCap(Paint.Cap.ROUND);
        paint.setColor(ui.accent);
        try (DataInputStream input = new DataInputStream(
            new BufferedInputStream(context.getAssets().open("Garden.wav")))) {
            PeakEnvelope waveform = new PeakEnvelope(input, 68);
            duration = (waveform.durationMs + 500) / 1000;
            peaks = waveform.levels;
        } catch (IOException missing) {
            setVisibility(GONE);
        }
    }

    String duration() { return Transcript.clock(duration * 1000); }

    @Override protected void onDraw(Canvas canvas) {
        float step = getWidth() / (float) peaks.length;
        float center = getHeight() * .5f;
        paint.setStrokeWidth(step * .62f);
        for (int i = 0; i < peaks.length; i++) {
            float x = (i + .5f) * step;
            float h = Math.max(.2f, peaks[i] * center * .91f);
            canvas.drawLine(x, center - h, x, center + h, paint);
        }
    }
}
