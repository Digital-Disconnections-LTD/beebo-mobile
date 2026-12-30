package com.digitaldisconnections.fieldscribe;

import org.junit.Test;
import java.util.Arrays;
import java.util.Collections;
import static org.junit.Assert.*;

public class TranscriptTest {
    private Transcript speech(String words) {
        return new Transcript(Collections.singletonList(new Transcript.Cue(120, 3456, words, null)), false);
    }

    @Test public void cleanIsReversibleAndRespectsCorrections() {
        Transcript raw = speech("um ship it friday no i mean thursday");
        Transcript clean = raw.toggle();
        assertEquals("Ship it Thursday.", clean.text());
        assertEquals("um ship it friday no i mean thursday", clean.toggle().text());
        Transcript edited = clean.edit(0, "Ship it Wednesday!");
        assertEquals("Ship it Wednesday!", edited.toggle().text());
        assertEquals("Ship it Thursday.", edited.edit(0, null).text());
        assertEquals("Can you call on Friday?", speech("can you call on friday").toggle().text());
        assertEquals("I hummed.", speech("i hummed").toggle().text());
    }

    @Test public void timestampsClampMonotonicallyAndSearchFindsTheCorrectLine() {
        Transcript.Builder builder = new Transcript.Builder(7000);
        builder.word("hello", -10, 470);
        builder.word("world", 460, 650);
        builder.word("meet", 1100, 1260);
        builder.word("tomorrow", 1260, 1580);
        builder.word("thanks", 6590, 7600);
        builder.word("ignored", 7600, 7810);
        Transcript sheet = builder.build();
        assertEquals("hello world\nmeet tomorrow\nthanks", sheet.text());
        assertEquals(0, sheet.cues.get(0).start);
        assertEquals(7000, sheet.cues.get(2).end);
        assertEquals(1, sheet.firstMatch(" ToMorrow "));
        assertEquals(-1, sheet.firstMatch("no match"));
        assertEquals(-1, sheet.firstMatch(""));
    }

    @Test public void conservativeEnglishFormattingOnlyTouchesCleanUneditedWords() {
        String raw = "hello priya please e-mail carlos to-night and call alex to morrow";
        Transcript result = speech(raw).toggle();
        assertEquals("Hello Priya please email Carlos tonight and call Alex tomorrow.", result.text());
        assertEquals(raw, result.toggle().text());
        assertEquals("Meet Amina today.", speech("meet amina to-day").toggle().text());
        assertEquals("Switch to night mode.", speech("switch to night mode").toggle().text());
        assertEquals("From day to day.", speech("from day to day").toggle().text());
        assertEquals("Tell me when it may end.", speech("tell me when it may end").toggle().text());
        assertEquals("please e-mail me", result.edit(0, "please e-mail me").text());
    }

    @Test public void sustainedQuietSeparatesAdjacentAlignedWordsWithoutChangingTheirTiming() {
        Transcript.Builder builder = new Transcript.Builder(1000);
        byte[] sound = new byte[8000];
        Arrays.fill(sound, (byte) 55);
        builder.observe(sound, sound.length);
        builder.observe(new byte[8000], 8000);
        builder.observe(sound, sound.length);
        builder.word("hello", 0, 430);
        builder.word("goodbye", 430, 720);
        Transcript sheet = builder.build();
        assertEquals("hello\ngoodbye", sheet.text());
        assertEquals(430, sheet.cues.get(1).start);
    }

    @Test public void exportsUseVisibleWordsWithExactTimesAndNoMarkupInjection() {
        Transcript result = new Transcript(Arrays.asList(
            new Transcript.Cue(0, 89, "hello", "Welcome"),
            new Transcript.Cue(900, 2000, "redacted", ""),
            new Transcript.Cue(3600098, 3600300, "world", "A < B\n\n& C")), false);
        assertEquals("1\n00:00:00,000 --> 00:00:00,089\nWelcome\n\n"
            + "2\n01:00:00,098 --> 01:00:00,300\nA < B & C\n\n", result.subtitle(false));
        assertEquals("WEBVTT\n\n00:00:00.000 --> 00:00:00.089\nWelcome\n\n"
            + "01:00:00.098 --> 01:00:00.300\nA &lt; B &amp; C\n\n", result.subtitle(true));
        assertEquals("2:00:00", Transcript.clock(7200000));
    }

    @Test public void noFakeTimingForLegacyText() {
        Transcript old = Transcript.untimed("Written before the update");
        assertFalse(old.timed());
        assertEquals(-1, old.firstMatch("before"));
        assertThrows(IllegalStateException.class, () -> old.subtitle(false));
    }

    @Test public void searchPreviewKeepsWholeWordsOnTheMatchingLine() {
        String text = "First line.\nPlease call Alex tomorrow morning.";
        int start = Transcript.excerptStart(text, text.indexOf("tomorrow"));
        assertEquals("Please call Alex tomorrow morning.", text.substring(start));
        assertEquals(0, Transcript.excerptStart(text, -1));
        assertEquals(0, Transcript.excerptStart("", 1));
        String longWord = "a".repeat(1000);
        assertTrue(Transcript.excerptStart(longWord, 900) >= 870);
    }

    @Test public void twoHoursOfCuesRetainLastWordAndHourBoundary() {
        Transcript.Builder builder = new Transcript.Builder(7200000);
        for (int start = 0; start < 7200000; start += 2500)
            builder.word(start == 7197500 ? "final" : "test", start, start + 1500);
        Transcript transcript = builder.build();
        assertEquals(2880, transcript.cues.size());
        assertEquals(2879, transcript.firstMatch("final"));
        assertTrue(transcript.subtitle(true).endsWith("01:59:57.500 --> 01:59:59.000\nfinal\n\n"));
    }
}
