package com.digitaldisconnections.fieldscribe;

import java.util.ArrayList;
import java.util.ArrayDeque;
import java.util.Collections;
import java.util.List;
import java.util.LinkedHashSet;
import java.util.Objects;
import java.util.Set;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** A correction belongs to a cue. Switching formatting never rewrites a user's correction. */
final class Transcript {
    private static final Pattern LINE_BREAKS = Pattern.compile("[\\r\\n\\u0085\\u2028\\u2029]+");
    private static final Pattern BLANK_LINE = Pattern.compile("[\\s\\p{Z}\\p{Cc}\\p{Cf}]+");
    private static final Pattern FILLER = Pattern.compile("(?i)\\b(?:um+|uh+|erm+)\\b[ ,]*");
    private static final Pattern PROPER_NOUNS = Pattern.compile(
        "\\b(?:i|monday|tuesday|wednesday|thursday|friday|saturday|sunday|january|february|april|"
        + "june|july|august|september|october|november|december|english|spanish|french)\\b");
    private static final Pattern QUESTION = Pattern.compile(
        "(?i)^(?:(?:what|when|where|why|how) (?:is|are|did|does|do|can|will|would)|"
        + "(?:can|could|will|would|do|did|are) (?:i|you|we|they))\\b.*");
    private static final Pattern REPAIR = Pattern.compile(
        "(?i)\\b[\\p{L}']+[, ]+no[, ]+i mean +(?=[\\p{L}'])");
    // The recognizer spells some compounds in older English forms. Never
    // join arbitrary adjacent words ("day to day", "switch to night mode").
    private static final Pattern COMPOUND = Pattern.compile(
        "\\b(?:to[ -]morrow|to-day|to-night|e-mail|week-end)\\b");
    // Only use unambiguous first names immediately after a greeting or
    // a verb addressing a person. No address book or user history is read.
    private static final Pattern ADDRESS = Pattern.compile(
        "\\b(?:hi|hello|dear|hey|call|phone|email|message|text|contact|tell|ask|remind|invite|thank|meet) "
        + "(alex|amina|anita|anya|carlos|daniel|david|elena|emma|fatima|hannah|james|jessica|juan|"
        + "kenji|liam|maria|mia|michael|nina|noah|olivia|priya|ravi|sara|sarah|sam|sophia|yuki)\\b");

    static final class Cue {
        final int start, end;
        final String original, correction, speaker;

        Cue(int start, int end, String original, String correction) {
            this(start, end, original, correction, null);
        }

        Cue(int start, int end, String original, String correction, String speaker) {
            this.start = start;
            this.end = end;
            this.original = original;
            this.correction = correction;
            this.speaker = speaker;
        }

        String words(boolean clean) {
            if (correction != null) return correction;
            if (!clean) return original;
            String text = FILLER.matcher(original).replaceAll("").trim();
            text = REPAIR.matcher(text).replaceAll("");
            Matcher compound = COMPOUND.matcher(text);
            StringBuffer joined = new StringBuffer();
            while (compound.find())
                compound.appendReplacement(joined, compound.group().replace("-", "").replace(" ", ""));
            text = compound.appendTail(joined).toString();
            Matcher addressed = ADDRESS.matcher(text);
            StringBuilder names = new StringBuilder(text);
            while (addressed.find()) {
                int i = addressed.start(1);
                names.setCharAt(i, Character.toUpperCase(names.charAt(i)));
            }
            Matcher matcher = PROPER_NOUNS.matcher(names);
            StringBuffer capitalized = new StringBuffer();
            while (matcher.find()) {
                String word = matcher.group();
                matcher.appendReplacement(capitalized, Character.toUpperCase(word.charAt(0)) + word.substring(1));
            }
            text = matcher.appendTail(capitalized).toString();
            if (text.isEmpty()) return "";
            int last = text.length() - 1;
            String mark = QUESTION.matcher(text).matches() ? "?" : ".";
            return Character.toUpperCase(text.charAt(0)) + text.substring(1)
                + (".!?".indexOf(text.charAt(last)) < 0 ? mark : "");
        }
    }

    final List<Cue> cues;
    final boolean clean;

    Transcript(List<Cue> cues, boolean clean) {
        this.cues = Collections.unmodifiableList(new ArrayList<>(cues));
        this.clean = clean;
    }

    static Transcript untimed(String text) {
        return new Transcript(Collections.singletonList(new Cue(0, 0, text, null)), false);
    }

    boolean timed() { return !cues.isEmpty() && cues.get(0).end > 0; }

    Transcript edit(int index, String replacement) {
        List<Cue> copy = new ArrayList<>(cues);
        Cue old = copy.get(index);
        copy.set(index, new Cue(old.start, old.end, old.original, replacement, old.speaker));
        return new Transcript(copy, clean);
    }

    Transcript nameSpeaker(int index, String raw) {
        if (!timed() || index < 0 || index >= cues.size()) return this;
        Cue cue = cues.get(index);
        String name = SpeakerName.parse(raw);
        if ((raw != null && name == null) || Objects.equals(name, cue.speaker)) return this;
        List<Cue> copy = new ArrayList<>(cues);
        copy.set(index, new Cue(cue.start, cue.end, cue.original, cue.correction, name));
        return new Transcript(copy, clean);
    }

    Set<String> speakerOptions() {
        Set<String> names = new LinkedHashSet<>();
        for (Cue cue : cues) if (cue.speaker != null) names.add(cue.speaker);
        return names;
    }

    Transcript toggle() { return new Transcript(cues, !clean); }

    int firstMatch(String query) {
        NoteSearch.Hit hit = new NoteSearch(query).cues(this);
        return hit == null ? -1 : hit.start;
    }

    // Keep the beginning of a nearby word when taking a short search excerpt.
    // A single long URL must not push the actual match out of view.
    static int excerptStart(String text, int match) {
        if (match <= 0) return 0;
        match = Math.min(match, text.length());
        int line = text.lastIndexOf('\n', match - 1) + 1;
        int start = Math.max(line, match - 15);
        int boundary = start;
        while (boundary > line && start - boundary < 16 && !Character.isWhitespace(text.charAt(boundary - 1)))
            boundary--;
        if (boundary == line || Character.isWhitespace(text.charAt(boundary - 1))) start = boundary;
        if (start > line && Character.isLowSurrogate(text.charAt(start))) start--;
        while (start < match && Character.isWhitespace(text.charAt(start))) start++;
        return start;
    }

    // text() remains the canonical unlabelled transcript for notebooks,
    // search, storage, combined files and all exports without an explicit opt-in.
    String text() { return text(false); }

    private String line(Cue cue, boolean includeSpeakers) {
        String words = LINE_BREAKS.matcher(cue.words(clean)).replaceAll(" ").trim();
        if (words.isEmpty() || BLANK_LINE.matcher(words).matches()) return "";
        return includeSpeakers && cue.speaker != null ? "[" + cue.speaker + "] " + words : words;
    }

    String text(boolean includeSpeakers) {
        StringBuilder result = new StringBuilder();
        for (Cue cue : cues) {
            String words = includeSpeakers ? line(cue, true) : cue.words(clean);
            if (words.isEmpty()) continue;
            if (result.length() > 0) result.append('\n');
            result.append(words);
        }
        return result.toString();
    }

    String subtitle(boolean webVtt) { return subtitle(webVtt, false); }

    String subtitle(boolean webVtt, boolean includeSpeakers) {
        if (!timed()) throw new IllegalStateException("Timestamps unavailable");
        StringBuilder result = new StringBuilder(webVtt ? "WEBVTT\n\n" : "");
        int index = 0;
        for (Cue cue : cues) {
            String words = line(cue, includeSpeakers);
            if (words.isEmpty()) continue;
            words = webVtt ? words.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
                : literalSubRip(words);
            if (!webVtt) result.append(++index).append('\n');
            result.append(timestamp(cue.start, webVtt)).append(" --> ")
                .append(timestamp(cue.end, webVtt)).append('\n').append(words).append("\n\n");
        }
        return result.toString();
    }

    // SubRip players commonly display HTML entities verbatim. Isolate markup
    // and ASS commands with a word joiner without changing ordinary punctuation.
    private static String literalSubRip(String text) {
        StringBuilder out = new StringBuilder(text.length());
        int lastClose = text.lastIndexOf('>');
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            out.append(c);
            if (i + 1 == text.length()) continue;
            char next = text.charAt(i + 1);
            if ((c == '<' && i < lastClose && (Character.isAlphabetic(text.codePointAt(i + 1))
                    || "/!?".indexOf(next) >= 0)) || (c == '{' && next == '\\')
                    || (c == '\\' && "nNh".indexOf(next) >= 0)) out.append('\u2060');
        }
        return out.toString();
    }

    private static String timestamp(int ms, boolean webVtt) {
        return String.format(Locale.US, "%02d:%02d:%02d%c%03d",
            ms / 3600000, ms / 60000 % 60, ms / 1000 % 60, webVtt ? '.' : ',', ms % 1000);
    }

    static String clock(int ms) {
        if (ms < 3600000) return String.format(Locale.US, "%02d:%02d", ms / 60000, ms / 1000 % 60);
        return String.format(Locale.US, "%d:%02d:%02d", ms / 3600000, ms / 60000 % 60, ms / 1000 % 60);
    }

    static final class Builder {
        private final List<Cue> cues = new ArrayList<>();
        private final StringBuilder words = new StringBuilder();
        private final ArrayDeque<Integer> pauses = new ArrayDeque<>();
        private final int duration;
        private int start, end;
        private int audioMs, quietMs;

        Builder(int duration) { this.duration = duration; }

        // Some forced word alignments run straight through audible pauses.
        // Measure 10 ms PCM peaks independently, without altering the audio
        // sent to recognition. All internal splits are on 20 ms boundaries.
        void observe(byte[] samples, int count) {
            for (int first = 0; first + 320 <= count; first += 320) {
                boolean quiet = true;
                for (int i = first; i < first + 320; i += 2) {
                    int sample = (samples[i] & 255) | (samples[i + 1] << 8);
                    if (Math.abs(sample) > 410) { quiet = false; break; }
                }
                if (quiet) quietMs += 10;
                else {
                    if (quietMs >= 220 && audioMs > quietMs) pauses.add(audioMs - quietMs / 2);
                    quietMs = 0;
                }
                audioMs += 10;
            }
        }

        void word(String word, int first, int last) {
            first = Math.max(end, first);
            last = Math.min(duration, last);
            if (word.isEmpty() || first >= last) return;
            while (!pauses.isEmpty() && pauses.peek() <= first + (last - first) / 2) {
                pauses.remove();
                flush();
            }
            if (first - end >= 400 || last - start > 5000 || words.length() + word.length() > 66) flush();
            if (words.length() == 0) start = first;
            else words.append(' ');
            words.append(word);
            end = last;
        }

        void flush() {
            if (words.length() == 0) return;
            cues.add(new Cue(start, end, words.toString(), null));
            words.setLength(0);
        }

        Transcript build() {
            flush();
            return new Transcript(cues, false);
        }
    }
}
