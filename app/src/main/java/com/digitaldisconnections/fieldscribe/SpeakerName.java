package com.digitaldisconnections.fieldscribe;

import java.nio.charset.StandardCharsets;
import java.text.BreakIterator;
import java.util.Locale;

/** The same validation applies to pasted names and optional labels read from storage. */
final class SpeakerName {
    private SpeakerName() { }

    static String parse(String raw) {
        if (raw == null) return null;
        StringBuilder name = new StringBuilder();
        boolean space = false, visible = false, join = false;
        for (int i = 0; i < raw.length();) {
            int cp = raw.codePointAt(i);
            i += Character.charCount(cp);
            if (Character.isSpaceChar(cp) || cp == '\t' || cp == '\n' || cp == '\r') {
                if (join) return null;
                space = name.length() != 0;
                continue;
            }
            int type = Character.getType(cp);
            // Keep joins inside words and compound emoji, never at a boundary.
            if (cp == 0x200c || cp == 0x200d) {
                if (!visible || space || join) return null;
                join = true;
            } else {
                if (type == Character.CONTROL || type == Character.FORMAT || type == Character.SURROGATE
                        || type == Character.UNASSIGNED || type == Character.PRIVATE_USE
                        || cp == 0x034f || cp == 0x115f || cp == 0x1160 || cp == 0x2800 || cp == 0x3164 || cp == 0xffa0)
                    return null;
                if (type != Character.NON_SPACING_MARK && type != Character.COMBINING_SPACING_MARK
                        && type != Character.ENCLOSING_MARK) {
                    visible = true;
                    join = false;
                }
            }
            if (space) name.append(' ');
            space = false;
            name.appendCodePoint(cp);
            if (name.length() > 192) return null;
        }
        if (!visible || join) return null;
        String value = name.toString();
        if (value.getBytes(StandardCharsets.UTF_8).length > 192) return null;
        if (name.length() > 48) {
            BreakIterator characters = BreakIterator.getCharacterInstance(Locale.ROOT);
            characters.setText(value);
            int count = 0;
            while (characters.next() != BreakIterator.DONE) {
                if (++count > 48) return null;
            }
        }
        return value;
    }
}
