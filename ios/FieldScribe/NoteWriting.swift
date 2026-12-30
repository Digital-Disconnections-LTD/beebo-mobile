import SwiftUI

struct NoteWriting: View {
    let entry: Entry
    let journal: Journal
    let notes: Bool
    let finder: NoteFind
    @State private var selection: TextSelection?
    @ScaledMetric private var readingHeight = 230

    private var selectedRange: NSRange? {
        guard let hit = finder.result, hit.source == (notes ? .notes : .transcript) else { return nil }
        return hit.range
    }

    private var bodyText: Binding<String> {
        let key: WritableKeyPath<Entry, String> = notes ? \.notes : \.transcript
        let id = entry.id
        return Binding(get: { (journal.entries.first(where: { $0.id == id }) ?? entry)[keyPath: key] },
                       set: { journal.edit(id, field: key, to: $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(notes ? "My notes" : "Transcript", systemImage: notes ? "square.and.pencil" : "waveform")
                .font(Stage.headline)
            if finder.visible {
                // Keep the entire text scrollable for context, even when the
                // match is hundreds of paragraphs into an untimed note.
                ResultPassage(text: bodyText.wrappedValue, range: selectedRange, notes: notes)
                    .frame(height: min(320, readingHeight))
            } else {
                TextField(notes ? "Ideas, decisions, next steps…" : "Enter a transcript",
                          text: bodyText, selection: $selection, axis: .vertical)
                    .lineLimit(6...16)
                    .accessibilityLabel(notes ? "Notes" : "Transcript")
                    .accessibilityIdentifier(notes ? "private-notes" : "transcript")
                    .disabled(!notes && journal.isProcessing(entry.id))
            }
        }
        .onChange(of: selectedRange, initial: true) {
            if let selectedRange, let zone = Range(selectedRange, in: bodyText.wrappedValue) {
                selection = TextSelection(range: zone)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Stage.panel, in: .rect(cornerRadius: 20))
    }
}

// TextField selection is visible only while it has keyboard focus. Search
// needs focus for typing, so use a read-only TextKit view for the selection.
private struct ResultPassage: UIViewRepresentable {
    let text: String
    let range: NSRange?
    let notes: Bool

    func makeUIView(context: Context) -> MatchTextView {
        let field = MatchTextView()
        field.isEditable = false
        field.backgroundColor = .clear
        field.adjustsFontForContentSizeCategory = true
        field.textContainerInset = .zero
        field.textContainer.lineFragmentPadding = 0
        field.accessibilityIdentifier = notes ? "private-notes" : "transcript"
        field.accessibilityLabel = notes ? "Notes" : "Transcript"
        return field
    }

    func updateUIView(_ field: MatchTextView, context: Context) {
        field.present(text, selection: range)
    }
}

final class MatchTextView: UITextView {
    private var active: NSRange?
    private var lastSize: CGSize = .zero
    private var scrollToMatch = false

    func present(_ value: String, selection: NSRange?) {
        let changed = text != value
        if changed {
            attributedText = NSAttributedString(string: value, attributes: [
                .font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label
            ])
            active = nil
        }
        guard active != selection || changed else { return }
        if let active, NSMaxRange(active) <= textStorage.length {
            textStorage.removeAttribute(.backgroundColor, range: active)
            textStorage.addAttribute(.foregroundColor, value: UIColor.label, range: active)
        }
        active = nil
        guard let selection, selection.location != NSNotFound, selection.length > 0,
              let found = Range(selection, in: value) else {
            accessibilityValue = value
            return
        }
        active = selection
        textStorage.addAttributes([.backgroundColor: UIColor(Stage.honey),
                                    .foregroundColor: UIColor(Stage.ink)], range: selection)
        accessibilityValue = String(value[found])
        scrollToMatch = true
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, let active, scrollToMatch || lastSize != bounds.size else { return }
        lastSize = bounds.size
        scrollToMatch = false
        scrollRangeToVisible(active)
    }
}
