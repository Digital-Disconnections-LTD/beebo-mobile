import SwiftUI
import UniformTypeIdentifiers

struct CombineTranscripts: View {
    @State private var selection: TranscriptSelection
    @State private var exporting = false
    @State private var document: TranscriptDocument?
    @State private var result: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type

    init(_ selection: TranscriptSelection) {
        _selection = State(initialValue: selection)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(selection.items) { item in
                        row(item)
                    }
                } header: {
                    Text("Tap two or more in the order you want.")
                        .textCase(nil).font(.subheadline)
                } footer: {
                    Text("Only titles and transcripts go into the file.")
                }
            }
            .navigationTitle("Combine transcripts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .safeAreaInset(edge: .bottom) { actions }
            .fileExporter(isPresented: $exporting, document: document, contentType: .plainText,
                          defaultFilename: document?.filename) { outcome in
                defer { document = nil }
                switch outcome {
                case .success(let url):
                    result = "Saved \(url.lastPathComponent)"
                case .failure(let error):
                    if (error as? CocoaError)?.code != .userCancelled {
                        result = "Couldn’t save the file. Try another folder."
                    }
                }
            }
        }
    }

    private func row(_ item: TranscriptSelection.Item) -> some View {
        let position = selection.order.firstIndex(of: item.id).map { $0 + 1 }
        return Button {
            result = nil
            selection.toggle(item.id)
        } label: {
            HStack(spacing: 12) {
                if let position {
                    Text("\(position)").monospacedDigit().font(.headline)
                        .frame(minWidth: 34, minHeight: 34)
                        .foregroundStyle(Stage.ink)
                        .background(Stage.honey, in: .capsule)
                } else {
                    Image(systemName: "circle").font(.title2)
                        .frame(minWidth: 34, minHeight: 34).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.headline).lineLimit(2)
                    Text(item.text).lineLimit(2).font(.subheadline).foregroundStyle(.secondary)
                    Text(item.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityValue(position.map { "Selected, number \($0)" } ?? "Not selected")
        .accessibilityAddTraits(position != nil ? .isSelected : [])
        .accessibilityIdentifier("combine-note")
    }

    private var actions: some View {
        let text = selection.combined
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 5)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(spacing: 8) {
            Text(result ?? "\(selection.order.count) selected").font(.subheadline)
            layout {
                Button("Save text file", systemImage: "doc.plaintext") {
                    guard let text else { return }
                    result = nil
                    document = TranscriptDocument(text: text, title: "Beebo transcripts", format: .txt)
                    exporting = true
                }.buttonStyle(.borderedProminent).accessibilityIdentifier("combine-save")
                ShareLink(item: text ?? "") { Label("Share text", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("combine-share")
            }
            .controlSize(.large)
            .disabled(text == nil)
        }
        .padding(.horizontal, 10).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
    }
}
