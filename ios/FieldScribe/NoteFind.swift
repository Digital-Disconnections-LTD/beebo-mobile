import SwiftUI

@MainActor @Observable
final class NoteFind {
    var visible = false
    var query = "" {
        didSet {
            if oldValue != query {
                position = 0
                index = nil
            }
        }
    }
    @ObservationIgnored private var generation = UUID()
    private(set) var index: TranscriptIndex?
    private(set) var position = 0
    var total: Int { index?.matches.count ?? 0 }

    var result: TranscriptIndex.Hit? {
        guard let index, index.matches.indices.contains(position) else { return nil }
        return index.matches[position]
    }

    func show(_ word: String = "") {
        query = word
        visible = true
    }

    func close() {
        visible = false
        query = ""
        position = 0
        index = nil
    }

    func refresh(_ item: Entry) async {
        let request = UUID()
        generation = request
        let word = query
        guard visible, !word.isEmpty else {
            position = 0
            index = nil
            return
        }
        // Coalesce typing. Never move a new query to an old result.
        do { try await Task.sleep(for: .milliseconds(85)) } catch { return }
        let operation = Task.detached(priority: .userInitiated) { TranscriptIndex(item, matching: word) }
        let values = await withTaskCancellationHandler {
            await operation.value
        } onCancel: {
            operation.cancel()
        }
        guard !Task.isCancelled, visible, word == query, generation == request else { return }
        position = 0
        index = values
    }

    func move(_ delta: Int) {
        guard total > 0 else { return }
        position = (position + delta + total) % total
    }

    func match(in cue: SpeechCue) -> NSRange? {
        guard let result else { return nil }
        return index?.portion(of: result, in: cue)
    }
}

struct FindPanel: View {
    @Bindable var finder: NoteFind
    let entry: Entry
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var type

    private var status: String {
        if finder.total > 0 { return "\(finder.position + 1) of \(finder.total)" }
        if finder.query.isEmpty { return "" }
        return finder.index == nil ? "Finding…" : "No matches"
    }

    private struct Request: Equatable {
        let term: String
        let transcript: String
        let notes: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    field.frame(minWidth: 122)
                    arrows.fixedSize()
                    dismiss
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack { field; dismiss }
                    arrows
                }
            }
            if let current = finder.result, let data = finder.index, current.firstTime == nil {
                Text(data.excerpt(for: current)).font(.callout)
                    .lineLimit(type.isAccessibilitySize ? 1 : 2).padding(.vertical, 3)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 5)
        .background(Stage.paper)
        .onAppear { focused = finder.query.isEmpty }
        .task(id: Request(term: finder.query, transcript: entry.transcript, notes: entry.notes)) {
            await finder.refresh(entry)
        }
    }

    private var field: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Find", text: $finder.query)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($focused)
                .accessibilityLabel("Find in transcript and notes")
                .accessibilityIdentifier("find-term")
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 9)
        .background(Stage.wash, in: .rect(cornerRadius: 12))
    }

    private var arrows: some View {
        HStack(spacing: 0) {
            Text(status).font(.footnote.monospacedDigit()).padding(.horizontal, 5)
                .accessibilityIdentifier("result-count")
            Button("Previous match", systemImage: "chevron.up") { focused = false; finder.move(-1) }
                .frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("find-previous")
            Button("Next match", systemImage: "chevron.down") { focused = false; finder.move(1) }
                .frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("find-next")
        }
        .labelStyle(.iconOnly)
        .disabled(finder.total < 2)
    }

    private var dismiss: some View {
        Button("Close search", systemImage: "xmark.circle.fill") { finder.close() }
            .labelStyle(.iconOnly).font(.title3)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityIdentifier("find-close")
    }
}
