package com.digitaldisconnections.fieldscribe;

import com.digitaldisconnections.fieldscribe.TranscriptExport.Format;
import java.util.ArrayList;
import java.util.Arrays;
import org.junit.Test;

import static org.junit.Assert.*;

public class SpeakerTest {
    private static final String NOTES = "Only in my notes.";
    private static final String LABELED = "[North Desk] ship it friday no i mean thursday\n"
        + "[Mei 👋] which box\n[North Desk] this one";

    private Transcript original() {
        return new Transcript(Arrays.asList(
            new Transcript.Cue(0, 2000, "ship it friday no i mean thursday", null),
            new Transcript.Cue(2037, 4000, "which box", null),
            new Transcript.Cue(4100, 6000, "this one", null)), false);
    }

    private Transcript labeled() {
        return original().nameSpeaker(2, "  North\n   Desk ").nameSpeaker(1, "Mei 👋").nameSpeaker(0, "North Desk");
    }

    @Test public void validatesVisibleSingleLineNamesAndUserPerceivedCharacterLimits() {
        assertEquals("North Desk", SpeakerName.parse(" \tNorth\u00a0\r\n\u2028Desk\u3000"));
        assertEquals("عمر", SpeakerName.parse("عمر"));
        assertEquals("یادداشت‌های", SpeakerName.parse("یادداشت‌های"));
        assertEquals("🧑🏾‍⚕️", SpeakerName.parse("🧑🏾‍⚕️"));
        for (String invalid : Arrays.asList(null, "", "  ", "\n", "\u200d", "\u200c", "\u034f", "\u0301",
                "\ufe0f", "\ud800", "\udc00", "\u2800", "\u3164", "Kai\u202ehidden", "Sam\0", "A\u200bB",
                "A\u034fB", "A\u2069B", "A\ufeff", "A\u061c", "A\u0007", "A\u0085", "A\u2060", "X".repeat(49),
                "🧑🏾‍⚕️".repeat(12))) {
            assertNull(invalid, SpeakerName.parse(invalid));
        }
        for (String valid : Arrays.asList("X".repeat(48), "e\u0301".repeat(48), "🌻".repeat(48),
                "🧑🏾‍⚕️".repeat(11))) assertEquals(valid, SpeakerName.parse(valid));
    }

    @Test public void appliesOnlyToOneTimedCueAndOptionsFollowFirstOccurrence() {
        Transcript base = original();
        Transcript other = Transcript.untimed("unrelated");
        assertSame(other, other.nameSpeaker(0, "Guest"));
        assertSame(base, base.nameSpeaker(-1, "Wrong"));
        assertSame(base, base.nameSpeaker(3, "Wrong"));
        Transcript named = labeled();
        assertSame(named, named.nameSpeaker(0, "\u202aTest"));
        assertSame(named, named.nameSpeaker(0, "   "));
        assertSame(named, named.nameSpeaker(0, " North   Desk "));
        assertEquals(Arrays.asList("North Desk", "Mei 👋"), new ArrayList<>(named.speakerOptions()));
        assertEquals(base.text(), named.text());
        assertEquals(-1, named.firstMatch("North Desk"));
        assertEquals(1, named.firstMatch("which box"));
        assertTrue(base.speakerOptions().isEmpty());
        Transcript changed = named.nameSpeaker(0, "Dispatch");
        assertEquals(Arrays.asList("Dispatch", "Mei 👋", "North Desk"), new ArrayList<>(changed.speakerOptions()));
        assertEquals("North Desk", changed.cues.get(2).speaker);
        assertEquals("North Desk", named.cues.get(0).speaker);
        Transcript removed = changed.nameSpeaker(0, null).nameSpeaker(1, null).nameSpeaker(2, null);
        assertTrue(removed.speakerOptions().isEmpty());
        assertEquals(base.text(), removed.text());
    }

    @Test public void correctionsAndUndoKeepNamesAndEmptyPassagesCarryNoLabel() {
        Transcript result = labeled().toggle().nameSpeaker(0, "Dispatch").edit(1, "The green box?").toggle();
        assertEquals(2037, result.cues.get(1).start);
        assertEquals("Mei 👋", result.cues.get(1).speaker);
        assertTrue(result.text(true).contains("[Mei 👋] The green box?"));
        assertTrue(result.text().contains("friday"));
        assertTrue(result.toggle().text(true).startsWith("[Dispatch] "));
        assertEquals("which box", result.edit(1, null).cues.get(1).words(false));
        assertEquals("Mei 👋", result.edit(1, null).cues.get(1).speaker);
        for (String blank : Arrays.asList("", " \n\r\t", "\u00a0\u2028", "\u200b")) {
            Transcript deleted = result.edit(1, blank);
            for (Format format : Format.values()) {
                String body = new TranscriptExport(format, false, true).render(deleted, NOTES);
                assertFalse(body.contains("Mei"));
                assertTrue(body.contains("Dispatch"));
                assertTrue(body.contains("North Desk"));
            }
        }
        assertEquals("[Mei 👋] first second", result.edit(1, "first\nsecond").text(true).split("\n")[1]);
    }

    @Test public void eachExportRequiresFreshIndependentOptInAndRoundTripsThroughPicker() {
        Transcript named = labeled();
        for (Format format : Format.values()) {
            TranscriptExport defaults = TranscriptExport.from(format.name());
            String baseline = defaults.render(original(), NOTES);
            assertEquals(baseline, defaults.render(named, NOTES));
            for (boolean includeNames : new boolean[]{true, false}) {
                for (boolean includeNotes : new boolean[]{true, false}) {
                    TranscriptExport choice = new TranscriptExport(format, includeNotes, includeNames);
                    String body = TranscriptExport.from(choice.key()).render(named, NOTES);
                    assertEquals(includeNames, body.contains("North Desk"));
                    assertEquals(includeNames, body.contains("Mei 👋"));
                    assertEquals(includeNotes && !format.captions(), body.contains("Only in my notes"));
                    assertEquals(format.captions(), body.contains(" --> "));
                    assertEquals(baseline, TranscriptExport.from(format.name()).render(named, NOTES));
                }
            }
        }
        assertEquals(LABELED, new TranscriptExport(Format.TXT, false, true).render(named, NOTES));
        assertEquals(LABELED + "\n\n" + NOTES, new TranscriptExport(Format.TXT, true, true).render(named, NOTES));
        assertEquals(named.text() + "\n\n" + NOTES, TranscriptExport.from("NOTES").render(named, NOTES));
        for (String invalid : Arrays.asList("SRT:notes", "TXT:speakers:foo", "TXT:notes:speakers:speakers"))
            assertThrows(IllegalArgumentException.class, () -> TranscriptExport.from(invalid));
    }

    @Test public void textAndCaptionsQuoteSyntaxInsideSpeakerNamesLiterally() {
        Transcript result = original().nameSpeaker(0, "A&B <i> [Lead]").edit(0, "Talk *(now)*.");
        String srt = result.subtitle(false, true);
        assertTrue(srt.startsWith("1\n00:00:00,000 --> 00:00:02,000\n[A&B <\u2060i> [Lead]] Talk *(now)*."));
        String vtt = result.subtitle(true, true);
        assertTrue(vtt.startsWith("WEBVTT\n\n00:00:00.000 --> 00:00:02.000\n[A&amp;B &lt;i&gt; [Lead]] Talk *(now)*."));
        String md = new TranscriptExport(Format.MARKDOWN, true, true).render(result, "    code\n\t===\n# Heading");
        assertTrue(md.startsWith("# Transcript\n\n\\[A\\&B \\<i\\> \\[Lead\\]\\] Talk \\*\\(now\\)\\*\\."));
        assertTrue(md.endsWith("&#32;&#32;&#32;&#32;code\n&#9;\\=\\=\\=\n\\# Heading"));
    }

    @Test public void untimedAndNotesOnlyTextNeverAcquireLabels() {
        Transcript untimed = Transcript.untimed("Old\n\n  original lines");
        TranscriptExport export = new TranscriptExport(Format.TXT, true, true);
        assertEquals(untimed.text(), export.render(untimed, ""));
        assertEquals(NOTES, export.render(Transcript.untimed(""), NOTES));
        assertEquals("", TranscriptExport.from("TXT").render(Transcript.untimed(""), NOTES));
        assertEquals("", TranscriptExport.from("MARKDOWN").render(Transcript.untimed(""), NOTES));
    }
}
