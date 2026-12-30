import SwiftUI

struct CueRow: View {
    let cue: SpeechCue
    let id: UUID
    let journal: Journal
    let player: VoicePlayback
    let match: NSRange?
    let speaker: String?
    @Environment(\.dynamicTypeSize) private var type
    @State private var naming = false
    @State private var editing = false
    @FocusState private var focus: Bool

    private var selected: Bool { player.playing && player.cue == cue.start }
    private var matching: Bool { match != nil }
    private var words: AttributedString {
        var result = AttributedString(cue.text.isEmpty ? "Add words" : cue.text)
        if let match, let range = Range(match, in: cue.text),
            let from = AttributedString.Index(range.lowerBound, within: result),
            let to = AttributedString.Index(range.upperBound, within: result)
        {
            result[from..<to].backgroundColor = Stage.honey
            result[from..<to].foregroundColor = Stage.ink
        }
        return result
    }
    private var text: Binding<String> {
        let start = cue.start
        return Binding(
            get: {
                journal.entries.first(where: { $0.id == id })?.cues?.first(where: { $0.start == start })?.text
                    ?? cue.text
            }, set: { journal.editCue(id, start: start, text: $0) })
    }

    private var speakerControl: some View {
        Button {
            player.pause()
            focus = false
            editing = false
            naming = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: speaker == nil ? "person.badge.plus" : "person.fill")
                Text(speaker ?? "Speaker").lineLimit(type.isAccessibilitySize ? 2 : 1)
            }
            .font(.subheadline.weight(.medium))
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .accessibilityLabel(speaker.map { "Speaker, " + $0 } ?? "Add speaker")
        .accessibilityHint("Choose a name for this passage.")
        .accessibilityIdentifier("speaker-cue")
        .disabled(journal.isProcessing(id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Button {
                    if selected { player.pause() } else { player.seek(cue.start, play: true) }
                } label: {
                    Label(Stage.time(cue.start), systemImage: selected ? "pause.fill" : "play.fill")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .background(Stage.honey.opacity(0.23), in: .capsule)
                }
                .disabled(player.player == nil)
                .accessibilityLabel((selected ? "Pause at " : "Play from ") + Stage.time(cue.start))
                .accessibilityIdentifier("play-cue")
                .layoutPriority(1)
                if !type.isAccessibilitySize { speakerControl }
                Spacer()
                Button(editing ? "Done" : "Edit words", systemImage: editing ? "checkmark" : "pencil") {
                    if !editing { player.pause() }
                    editing.toggle()
                    focus = editing
                }
                .labelStyle(.iconOnly)
                .disabled(journal.isProcessing(id))
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("edit-cue")
            }
            if type.isAccessibilitySize { speakerControl }
            if editing {
                TextField("Transcript", text: text, axis: .vertical)
                    .lineLimit(2...).focused($focus)
                    .accessibilityIdentifier("cue-text")
                    .onChange(of: focus) { if !focus { editing = false } }
                    .onAppear { focus = true }
            } else {
                Button {
                    player.pause()
                    editing = true
                } label: {
                    Text(words)
                        .lineSpacing(3)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .multilineTextAlignment(.leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edit this part of the transcript.")
                .accessibilityIdentifier("cue-words")
                .disabled(journal.isProcessing(id))
            }
        }
        .sheet(isPresented: $naming) {
            let item = journal.entries.first(where: { $0.id == id })
            PassageSpeaker(start: cue.start, current: speaker, options: item?.speakerOptions ?? []) { name in
                journal.nameSpeaker(id, at: cue.start, name: name)
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 11)
        .background(Stage.panel, in: .rect(cornerRadius: 19))
        .overlay {
            RoundedRectangle(cornerRadius: 19)
                .stroke(
                    selected || matching ? Stage.honey : .secondary.opacity(0.23),
                    lineWidth: selected || matching ? 2 : 1)
        }
    }
}

private struct PassageSpeaker: View {
    let start: Double
    let current: String?
    let options: [String]
    let assign: (String?) -> Void
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    private var value: String? { Entry.speakerName(name) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name or role", text: $name)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .accessibilityIdentifier("speaker-name")
                        .onSubmit { if let value { pick(value) } }
                } header: {
                    Text("Speaker at \(Stage.time(start))").textCase(nil)
                } footer: {
                    if !name.isEmpty && value == nil {
                        Text("Use a short name or role, up to 48 characters.")
                    } else {
                        Text("Applies to this passage only.")
                    }
                }
                if !options.isEmpty {
                    Section("In this recording") {
                        ForEach(options, id: \.self) { option in
                            Button {
                                pick(option)
                            } label: {
                                HStack {
                                    Text(option)
                                    Spacer()
                                    if current == option { Image(systemName: "checkmark") }
                                }
                                .frame(minHeight: 36)
                            }
                            .accessibilityAddTraits(current == option ? .isSelected : [])
                        }
                    }
                }
                if current != nil {
                    Section {
                        Button("Remove name", role: .destructive) { pick(nil) }
                            .accessibilityIdentifier("speaker-remove")
                    }
                }
            }
            .navigationTitle("Who’s speaking?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { if let value { pick(value) } }
                        .disabled(value == nil)
                        .accessibilityIdentifier("speaker-save")
                }
            }
            .onAppear { name = current ?? "" }
        }
        .tint(Stage.accent)
    }

    private func pick(_ value: String?) {
        assign(value)
        dismiss()
    }
}
