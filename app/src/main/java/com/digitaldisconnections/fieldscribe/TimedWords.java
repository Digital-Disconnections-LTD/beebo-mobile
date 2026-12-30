package com.digitaldisconnections.fieldscribe;

/** Join the model's subword pieces before handing whole words to the cue builder. */
final class TimedWords implements NemoDecoder.Consumer {
    private final Transcript.Builder builder;
    private final StringBuilder word = new StringBuilder();
    private final int offset, limit;
    private int start, last;

    TimedWords(Transcript.Builder builder, int offset, int duration) {
        this.builder = builder;
        this.offset = offset;
        this.limit = offset + duration;
    }

    @Override public void accept(String piece, int startMs) {
        int at = offset + startMs;
        if (piece.startsWith(" ")) {
            flush(at);
            piece = piece.substring(1);
        }
        if (piece.isEmpty()) return;
        if (word.length() == 0) start = at;
        word.append(piece);
        last = at;
    }

    // CTC emits token positions, not end times. Give the last piece a
    // short tail, bounded by the next word and the end of this window.
    private void flush(int next) {
        if (word.length() == 0) return;
        builder.word(word.toString(), start, Math.min(next, Math.min(limit, last + 200)));
        word.setLength(0);
    }

    void finish() { flush(limit); }
}
