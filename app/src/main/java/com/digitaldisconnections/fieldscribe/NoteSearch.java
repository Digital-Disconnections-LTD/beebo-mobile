package com.digitaldisconnections.fieldscribe;

import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Treat a cue break like a space while retaining offsets in the original text. */
final class NoteSearch {
    private static final Pattern SPACE = Pattern.compile("[\\s\\p{Z}]+");
    private final Pattern phrase;

    static final class Hit {
        final int start, end;
        Hit(int start, int end) { this.start = start; this.end = end; }
    }

    NoteSearch(String query) {
        StringBuilder regex = new StringBuilder();
        for (String part : SPACE.split(query.trim())) {
            if (part.isEmpty()) continue;
            if (regex.length() > 0) regex.append(SPACE.pattern());
            regex.append(Pattern.quote(part));
        }
        phrase = regex.length() == 0 ? null
            : Pattern.compile(regex.toString(), Pattern.CASE_INSENSITIVE | Pattern.UNICODE_CASE);
    }

    boolean empty() { return phrase == null; }

    Hit find(String text) {
        if (empty()) return null;
        Matcher match = phrase.matcher(text);
        return match.find() ? new Hit(match.start(), match.end()) : null;
    }

    Hit cues(Transcript sheet) {
        if (empty() || !sheet.timed()) return null;
        Hit hit = find(sheet.text());
        if (hit == null) return null;
        int first = -1, offset = 0;
        for (int i = 0; i < sheet.cues.size(); i++) {
            String words = sheet.cues.get(i).words(sheet.clean);
            if (words.isEmpty()) continue;
            offset += words.length();
            if (first < 0 && hit.start < offset) first = i;
            if (hit.end <= offset) return new Hit(first, i + 1);
            offset++;
        }
        return null;
    }
}
