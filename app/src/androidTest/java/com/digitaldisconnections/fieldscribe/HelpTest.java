package com.digitaldisconnections.fieldscribe;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Intent;
import android.graphics.Rect;
import android.os.SystemClock;
import android.view.View;
import android.view.inspector.WindowInspector;
import android.widget.TextView;

import androidx.test.core.app.ActivityScenario;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import java.util.ArrayList;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.Test;
import org.junit.runner.RunWith;
import static org.junit.Assert.*;

@RunWith(AndroidJUnit4.class)
public class HelpTest {
    private static TextView label(String title) {
        for (View root : WindowInspector.getGlobalWindowViews()) {
            ArrayList<View> found = new ArrayList<>();
            root.findViewsWithText(found, title, View.FIND_VIEWS_WITH_TEXT);
            for (View label : found) {
                if (label instanceof TextView && title.contentEquals(((TextView) label).getText()))
                    return (TextView) label;
            }
        }
        throw new AssertionError(title);
    }

    // The main queue can be idle before Android gives the dialog focus.
    // performClick() alone reports success even if the listener rejects the action.
    private static void awaitButton(Instrumentation runner, int titleId) {
        String title = runner.getTargetContext().getString(titleId);
        AtomicBoolean ready = new AtomicBoolean();
        long deadline = SystemClock.uptimeMillis() + 5000;
        do {
            runner.runOnMainSync(() -> {
                TextView button = label(title);
                if (!button.hasWindowFocus() || !button.isLaidOut() || !button.isEnabled()) return;
                Rect bounds = new Rect();
                button.getDrawingRect(bounds);
                button.requestRectangleOnScreen(bounds, true);
                Rect visible = new Rect();
                ready.set(button.getLocalVisibleRect(visible) && visible.height() == button.getHeight()
                    && visible.width() == button.getWidth());
            });
            if (ready.get()) return;
            SystemClock.sleep(16);
        } while (SystemClock.uptimeMillis() < deadline);
        fail("Button did not become visible in the focused dialog: " + title);
    }

    @Test public void localHelpOnlyOpensTheSelectedPageAfterConfirmation() {
        Instrumentation runner = InstrumentationRegistry.getInstrumentation();
        AtomicReference<Intent> opened = new AtomicReference<>();
        Instrumentation.ActivityMonitor monitor = new Instrumentation.ActivityMonitor() {
            @Override public Instrumentation.ActivityResult onStartActivity(Intent request) {
                assertNull(opened.getAndSet(request));
                return new Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null);
            }
        };
        try (ActivityScenario<MainActivity> screen = ActivityScenario.launch(MainActivity.class)) {
            runner.addMonitor(monitor);
            try {
                for (boolean donate : new boolean[]{false, true}) {
                    screen.onActivity(MainActivity::info);
                    awaitButton(runner, donate ? R.string.hackpgh_donate : R.string.project_source);
                    screen.onActivity(host -> {
                        assertTrue(label("About Beebo").isAccessibilityHeading());
                        assertTrue(label("Support HackPGH").isAccessibilityHeading());
                        String copy = host.getString(R.string.hackpgh_body);
                        assertTrue(copy.contains("open-source") && copy.contains("Pittsburgh"));
                        assertNotNull(label(copy));
                        assertNull(opened.get());
                        assertTrue(label(donate ? "Donate to HackPGH" : "View source on GitHub").performClick());
                    });
                    runner.waitForIdleSync();
                    Intent intent = opened.getAndSet(null);
                    assertNotNull("Expected the selected About link", intent);
                    assertEquals(Intent.ACTION_VIEW, intent.getAction());
                    assertEquals(donate ? "https://members.hackpgh.org/donate"
                        : "https://github.com/Digital-Disconnections-LTD/beebo-mobile", intent.getDataString());
                    assertNull(intent.getExtras());
                }
                for (boolean support : new boolean[]{true, false}) {
                    for (boolean visit : new boolean[]{false, true}) {
                        screen.onActivity(MainActivity::info);
                        awaitButton(runner, support ? R.string.app_support : R.string.privacy_policy);
                        screen.onActivity(host -> {
                            TextView choice = label(host.getString(support ? R.string.app_support : R.string.privacy_policy));
                            assertTrue(choice.performClick());
                        });
                        awaitButton(runner, R.string.open_website);
                        screen.onActivity(host -> {
                            View root = label(host.getString(R.string.open_website)).getRootView();
                            String text = ((TextView) root.findViewById(android.R.id.message)).getText().toString();
                            assertEquals(support, text.contains(host.getString(R.string.import_guide)));
                            assertEquals(support, text.contains("Record"));
                            assertEquals(!support, text.contains("clipboard"));
                            assertNull(opened.get());
                            View action = root.findViewById(visit ? android.R.id.button1 : android.R.id.button2);
                            Rect visible = new Rect();
                            assertTrue(action.getLocalVisibleRect(visible));
                            assertEquals(action.getHeight(), visible.height());
                            assertEquals(action.getWidth(), visible.width());
                            assertTrue(action.performClick());
                        });
                        runner.waitForIdleSync();
                        if (!visit) assertNull(opened.get());
                        else {
                            Intent intent = opened.getAndSet(null);
                            assertNotNull("Expected the confirmed website", intent);
                            assertEquals(Intent.ACTION_VIEW, intent.getAction());
                            assertEquals("https://digitaldisconnections.com/apps/" + (support ? "support" : "privacy")
                                + ".html#67-transcription", intent.getDataString());
                        }
                    }
                }
            } finally {
                runner.removeMonitor(monitor);
            }
        }
    }
}
