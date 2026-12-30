package com.digitaldisconnections.fieldscribe;

/** A one-use export request. Only the format and explicit choices survive a
 * document picker round trip. Names never enter the canonical transcript. */
final class TranscriptExport {
    enum Format {
        TXT("text/plain", ".txt"), MARKDOWN("text/markdown", ".md"),
        SRT("application/x-subrip", ".srt"), VTT("text/vtt", ".vtt");

        final String mime, extension;

        Format(String mime, String extension) {
            this.mime = mime;
            this.extension = extension;
        }

        boolean captions() { return this == SRT || this == VTT; }
    }

    final Format format;
    final boolean notes, speakers;

    TranscriptExport(Format format, boolean notes, boolean speakers) {
        this.format = format;
        this.notes = notes && !format.captions();
        this.speakers = speakers;
    }

    String key() {
        return format.name() + (notes ? ":notes" : "") + (speakers ? ":speakers" : "");
    }

    static TranscriptExport from(String key) {
        // A picker launched by the previous version may still return.
        if ("NOTES".equals(key)) return new TranscriptExport(Format.TXT, true, false);
        Format format = Format.valueOf(key.split(":", 2)[0]);
        TranscriptExport request = new TranscriptExport(format, key.contains(":notes"), key.contains(":speakers"));
        if (!request.key().equals(key)) throw new IllegalArgumentException("Unknown export choice");
        return request;
    }

    String render(Transcript transcript, String myNotes) {
        if (format.captions()) return transcript.subtitle(format == Format.VTT, speakers);
        String body = transcript.text(speakers && !transcript.speakerOptions().isEmpty());
        if (notes && !myNotes.trim().isEmpty())
            body = body.trim().isEmpty() ? myNotes : body + "\n\n" + myNotes;
        if (body.trim().isEmpty()) return "";
        return format == Format.MARKDOWN ? markdown(body) : body;
    }

    // Preserve literal words, names and indentation in CommonMark, including
    // links, raw HTML, heading underlines and lines beginning with a tab.
    private static String markdown(String text) {
        StringBuilder body = new StringBuilder("# Transcript\n\n");
        boolean indent = true;
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (indent && (c == ' ' || c == '\t')) {
                body.append(c == ' ' ? "&#32;" : "&#9;");
                continue;
            }
            if ("\\`*_{}[]()#+-.!|>~<&=".indexOf(c) >= 0) body.append('\\');
            body.append(c);
            indent = c == '\n' || c == '\r';
        }
        return body.toString();
    }
}
