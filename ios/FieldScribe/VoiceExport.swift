import SwiftUI
import UniformTypeIdentifiers

struct VoiceExport: View {
    let entry: Entry
    let audioAvailable: Bool
    @State private var includeNotes = false
    @State private var includeSpeakers = false
    @State private var copied = false
    @State private var document: TranscriptDocument?
    @State private var exporting = false
    @State private var failure: String?
    @State private var saved: String?
    @Environment(\.dismiss) private var dismiss

    private var text: String {
        entry.exportText(includingNotes: includeNotes, includingSpeakers: includeSpeakers)
    }
    private var noText: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if entry.speakers != nil {
                        Toggle("Include speaker names", isOn: $includeSpeakers)
                            .tint(Stage.accent)
                            .onChange(of: includeSpeakers) { copied = false }
                            .accessibilityIdentifier("include-speakers")
                    }
                    if !entry.notes.isEmpty {
                        Toggle("Include notes with text", isOn: $includeNotes)
                            .tint(Stage.accent)
                            .onChange(of: includeNotes) { copied = false }
                            .accessibilityIdentifier("include-notes")
                    }
                    Button(copied ? "Copied" : "Copy text", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]], options: [.localOnly: true])
                        copied = true
                    }
                    .accessibilityIdentifier("copy-text")
                    .disabled(noText)
                    ShareLink(item: text) { Label("Share text", systemImage: "square.and.arrow.up") }
                        .disabled(noText)
                    Button("Save as text", systemImage: "doc.plaintext") { prepare(.txt) }
                        .disabled(noText).accessibilityIdentifier("save-txt")
                    Button("Save as Markdown", systemImage: "text.alignleft") { prepare(.markdown) }
                        .disabled(noText)
                } header: {
                    Text("Text")
                } footer: {
                    if entry.speakers != nil && includeSpeakers {
                        Text("Text and subtitles will include the names you added.")
                    }
                    if !entry.notes.isEmpty {
                        if includeNotes {
                            Text(entry.hasTiming
                                 ? "Notes follow the transcript in text and Markdown. Subtitles leave them out."
                                 : "Notes follow the transcript in text and Markdown.")
                        } else {
                            Text("Your notes stay out of exports.")
                        }
                    }
                }
                if entry.hasTiming {
                    Section("Subtitles") {
                        Button("Save SubRip (.srt)", systemImage: "captions.bubble") { prepare(.srt) }
                            .accessibilityIdentifier("save-srt")
                        Button("Save WebVTT (.vtt)", systemImage: "captions.bubble") { prepare(.vtt) }
                            .accessibilityIdentifier("save-vtt")
                    }
                }
                if audioAvailable {
                    Section("Recording") {
                        let audio = SharedRecording(entry: entry)
                        ShareLink(item: audio, preview: SharePreview(audio.name, image: Image(systemName: "waveform"))) {
                            Label("Share audio", systemImage: "waveform")
                        }
                            .accessibilityIdentifier("share-audio")
                    }
                }
                if let saved { Label(saved, systemImage: "checkmark.circle.fill") }
                if let failure { Label(failure, systemImage: "exclamationmark.triangle") }
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .fileExporter(isPresented: $exporting, document: document,
                          contentType: document?.contentType ?? .plainText,
                          defaultFilename: document?.filename) { result in
                switch result {
                case .success(let url): saved = "Saved \(url.lastPathComponent)"
                case .failure(let reason):
                    if (reason as? CocoaError)?.code != .userCancelled {
                        failure = "Couldn’t save the file. Try another folder."
                    }
                }
                document = nil
            }
        }
    }

    private func prepare(_ format: TranscriptFormat) {
        saved = nil
        failure = nil
        guard let text = entry.rendered(format, includingNotes: includeNotes,
                                        includingSpeakers: includeSpeakers) else {
            failure = "There’s no text to export."
            return
        }
        document = TranscriptDocument(text: text, title: entry.displayTitle, format: format)
        exporting = true
    }
}

// The share sheet can request a copy with a useful name without receiving
// write access to the original note or any of its private metadata.
private struct SharedRecording: Transferable {
    let url: URL
    let name: String

    init(entry: Entry) {
        url = entry.audio
        name = ExportName.stem(entry.displayTitle, fallback: "Recording") + "." + entry.fileExtension
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .audio) { audio in
            SentTransferredFile(audio.url, allowAccessingOriginalFile: false)
        }
        .suggestedFileName { $0.name }
    }
}
