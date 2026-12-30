import SwiftUI

struct NoteRow: View {
    let entry: Entry
    let journal: Journal
    let term: String

    private var snippet: String {
        guard !term.isEmpty else { return entry.transcript }
        let search = TranscriptIndex.Phrase(term)
        let speech = search.first(in: entry.transcript)
        let body = speech == nil ? entry.notes : entry.transcript
        guard let hit = speech ?? search.first(in: entry.notes),
              let range = Range(hit, in: body) else { return entry.transcript }
        var lead = body.index(range.lowerBound, offsetBy: -35, limitedBy: body.startIndex) ?? body.startIndex
        if lead != body.startIndex && !body[body.index(before: lead)].isWhitespace,
           let firstSpace = body[lead..<range.lowerBound].firstIndex(where: \.isWhitespace) {
            lead = body.index(after: firstSpace)
        }
        let tail = body.index(range.upperBound, offsetBy: 140, limitedBy: body.endIndex) ?? body.endIndex
        let excerpt = body[lead..<tail].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (lead == body.startIndex ? "" : "…") + excerpt
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if entry.bookmarked == true {
                        Image(systemName: "pin.fill").font(.caption)
                            .foregroundStyle(Stage.accent).accessibilityLabel("Pinned")
                    }
                    Text(entry.displayTitle).font(Stage.headline).lineLimit(2)
                }
                if journal.unsaved.contains(entry.id) {
                    Label("Unsaved edits", systemImage: "exclamationmark.triangle").font(.footnote)
                } else if journal.recognizing == entry.id {
                    ProgressView("Transcribing", value: journal.progress)
                        .font(.footnote).tint(Stage.accent)
                } else if journal.queue.contains(entry.id) {
                    Label("Waiting to transcribe", systemImage: "clock").font(.footnote)
                } else if journal.failures[entry.id] != nil {
                    Label("Open to retry", systemImage: "arrow.clockwise").font(.footnote)
                } else if entry.recordingSession != nil && snippet.isEmpty {
                    Label("Check recording", systemImage: "exclamationmark.circle").font(.footnote)
                } else if !snippet.isEmpty {
                    Text(snippet).font(.subheadline).lineLimit(2).foregroundStyle(.secondary)
                } else {
                    Label("No transcript yet", systemImage: "waveform")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Text(entry.created.formatted(date: .abbreviated, time: .shortened))
                    if let duration = entry.duration {
                        Text("·").accessibilityHidden(true)
                        Text(Stage.time(duration.rounded())).monospacedDigit()
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.footnote.bold())
                .foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(16)
        .background(Stage.panel, in: .rect(cornerRadius: 19))
        .overlay { RoundedRectangle(cornerRadius: 19).stroke(.secondary.opacity(0.2)) }
        .contentShape(.rect(cornerRadius: 19))
    }
}
