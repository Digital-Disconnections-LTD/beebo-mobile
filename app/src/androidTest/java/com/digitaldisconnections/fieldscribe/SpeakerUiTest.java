package com.digitaldisconnections.fieldscribe;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.SystemClock;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.EditText;
import androidx.core.content.IntentCompat;
import androidx.test.core.app.ActivityScenario;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;

import java.io.File;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Arrays;

import static org.junit.Assert.*;

/** Intercept the chooser and file picker in process, never send to a recipient. */
@RunWith(AndroidJUnit4.class)
public class SpeakerUiTest {
    private final Instrumentation runner = InstrumentationRegistry.getInstrumentation();
    private final Context app = runner.getTargetContext();
    private final Journal journal = new Journal(app);
    private File file;

    @Before public void prepare() throws Exception {
        file = File.createTempFile("SpeakerQA", ".wav", journal.folder);
        try (InputStream in = app.getAssets().open("Garden.wav")) {
            Wave.copy(in, file);
        }
        journal.title(file, "Garden");
        journal.notes(file, "Notes only");
        Transcript words = new Transcript(Arrays.asList(
            new Transcript.Cue(0, 2000, "The garden", null),
            new Transcript.Cue(2250, 4250, "The flowers", null)), false);
        assertTrue(journal.write(file, words.nameSpeaker(0, "Host")));
    }

    @After public void cleanup() {
        if (file != null && file.exists()) assertTrue(journal.delete(file));
    }

    private static <T extends View> T find(View view, Class<T> type, String label) {
        if (type.isInstance(view) && (label == null || label.contentEquals(((Button) view).getText())))
            return type.cast(view);
        if (view instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) view;
            for (int i = 0; i < group.getChildCount(); i++) {
                T found = find(group.getChildAt(i), type, label);
                if (found != null) return found;
            }
        }
        return null;
    }

    private static Button button(AlertDialog dialog, String label) {
        Button button = find(dialog.getWindow().getDecorView(), Button.class, label);
        assertNotNull(label, button);
        return button;
    }

    private AlertDialog picker(MainActivity host, boolean writable) {
        Transcript current = journal.read(file);
        return new SpeakerDialog(host, current.cues.get(1), current.speakerOptions(),
            name -> writable && journal.writeSpeakers(file, current.nameSpeaker(1, name))).window();
    }

    @Test public void pickerReusesChangesAndRemovesOnlyThisTimestamp() {
        try (ActivityScenario<MainActivity> screen = ActivityScenario.launch(MainActivity.class)) {
            AlertDialog[] active = new AlertDialog[1];
            screen.onActivity(host -> active[0] = picker(host, true));
            runner.waitForIdleSync();
            screen.onActivity(host -> {
                AlertDialog first = active[0];
                assertFalse(first.getButton(AlertDialog.BUTTON_POSITIVE).isEnabled());
                button(first, "Host").performClick();
                assertFalse(first.isShowing());
                assertEquals("Host", journal.read(file).cues.get(1).speaker);

                active[0] = picker(host, true);
            });
            runner.waitForIdleSync();
            screen.onActivity(host -> {
                AlertDialog next = active[0];
                EditText input = find(next.getWindow().getDecorView(), EditText.class, null);
                assertEquals("Host", input.getText().toString());
                assertTrue(input.getHeight() >= host.ui.dp(48));
                input.setText("Guest\u202e");
                assertFalse(next.getButton(AlertDialog.BUTTON_POSITIVE).isEnabled());
                StringBuilder glyphs = new StringBuilder();
                for (int i = 0; i < 48; i++) glyphs.append("🌻");
                input.setText(glyphs);
                assertTrue(next.getButton(AlertDialog.BUTTON_POSITIVE).isEnabled());
                input.setText(glyphs.append("X"));
                assertFalse(next.getButton(AlertDialog.BUTTON_POSITIVE).isEnabled());
                input.setText("  North\n  Desk  ");
                assertTrue(next.getButton(AlertDialog.BUTTON_POSITIVE).isEnabled());
                next.getButton(AlertDialog.BUTTON_POSITIVE).performClick();
                assertEquals("North Desk", journal.read(file).cues.get(1).speaker);

                active[0] = picker(host, false);
            });
            runner.waitForIdleSync();
            screen.onActivity(host -> {
                AlertDialog blocked = active[0];
                button(blocked, "Host").performClick();
                assertTrue(blocked.isShowing());
                assertEquals("North Desk", journal.read(file).cues.get(1).speaker);
                blocked.cancel();
                active[0] = picker(host, true);
            });
            runner.waitForIdleSync();
            screen.onActivity(host -> {
                AlertDialog last = active[0];
                button(last, host.getString(R.string.speaker_remove)).performClick();
                assertNull(journal.read(file).cues.get(1).speaker);
                assertEquals("Host", journal.read(file).cues.get(0).speaker);
                assertEquals("The garden\nThe flowers", journal.text(file));
            });
        }
    }

    @Test public void shortestNameKeepsTouchTargetAndTimestampForAccessibility() {
        assertTrue(journal.writeSpeakers(file, journal.read(file).nameSpeaker(0, "I")));
        try (ActivityScenario<MainActivity> screen = ActivityScenario.launch(MainActivity.class)) {
            screen.onActivity(host -> {
                host.query = "the garden";
                host.open(file);
            });
            runner.waitForIdleSync();
            screen.onActivity(host -> {
                Button name = find(host.getWindow().getDecorView(), Button.class, "I");
                assertNotNull(name);
                assertTrue(name.getWidth() >= host.ui.dp(48));
                assertTrue(name.getHeight() >= host.ui.dp(48));
                assertEquals(host.getString(R.string.edit_speaker_at, "00:00", "I"), name.getContentDescription());
            });
        }
    }

    private static final class Destination extends Instrumentation.ActivityMonitor {
        volatile Intent intent;
        volatile File target;

        @Override public Instrumentation.ActivityResult onStartActivity(Intent request) {
            intent = request;
            if (Intent.ACTION_CREATE_DOCUMENT.equals(request.getAction()) && target != null)
                return new Instrumentation.ActivityResult(Activity.RESULT_OK, new Intent().setData(Uri.fromFile(target)));
            return new Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null);
        }
    }

    private void export(MainActivity host, int action, boolean withNames, boolean withNotes) {
        AlertDialog dialog = new Exports(host, file).present();
        CheckBox names = (CheckBox) button(dialog, host.getString(R.string.include_speakers));
        CheckBox notes = (CheckBox) button(dialog, host.getString(R.string.include_notes));
        assertFalse(names.isChecked());
        assertFalse(notes.isChecked());
        if (withNames) names.performClick();
        if (withNotes) notes.performClick();
        button(dialog, host.getString(action)).performClick();
        assertFalse(dialog.isShowing());
    }

    @Test public void shareIntentAndSavedDocumentsRespectOneUseChoices() throws Exception {
        try (ActivityScenario<MainActivity> screen = ActivityScenario.launch(MainActivity.class)) {
            screen.onActivity(host -> host.open(file));
            Destination destination = new Destination();
            runner.addMonitor(destination);
            try {
                for (boolean names : new boolean[]{true, false}) {
                    for (boolean notes : new boolean[]{true, false}) {
                        screen.onActivity(host -> export(host, R.string.share_text, names, notes));
                        assertEquals(Intent.ACTION_CHOOSER, destination.intent.getAction());
                        Intent send = IntentCompat.getParcelableExtra(destination.intent, Intent.EXTRA_INTENT, Intent.class);
                        assertNotNull(send);
                        assertEquals(Intent.ACTION_SEND, send.getAction());
                        assertFalse(send.hasExtra(Intent.EXTRA_STREAM));
                        assertEquals((names ? "[Host] " : "") + "The garden\nThe flowers" + (notes ? "\n\nNotes only" : ""),
                            send.getStringExtra(Intent.EXTRA_TEXT));
                    }
                    for (int action : new int[]{R.string.save_text, R.string.save_markdown,
                            R.string.save_subrip, R.string.save_webvtt}) {
                        File out = File.createTempFile("SpeakerQA", ".output", app.getCacheDir());
                        try {
                            destination.target = out;
                            screen.onActivity(host -> export(host, action, names, true));
                            assertEquals(Intent.ACTION_CREATE_DOCUMENT, destination.intent.getAction());
                            for (int i = 0; out.length() == 0 && i < 100; i++) SystemClock.sleep(40);
                            String body = new String(Files.readAllBytes(out.toPath()), StandardCharsets.UTF_8);
                            assertTrue(body.contains("The flowers"));
                            assertEquals(names, body.contains("Host"));
                            assertEquals(action == R.string.save_text || action == R.string.save_markdown,
                                body.contains("Notes only"));
                            assertEquals(action == R.string.save_markdown, body.startsWith("# Transcript\n"));
                            assertEquals(action == R.string.save_webvtt, body.startsWith("WEBVTT"));
                        } finally {
                            destination.target = null;
                            assertTrue(out.delete());
                        }
                    }
                }
            } finally {
                runner.removeMonitor(destination);
            }
        }
    }
}
