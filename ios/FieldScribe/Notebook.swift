import SwiftUI
import UniformTypeIdentifiers

struct Notebook: View {
    let journal: Journal
    @Binding var query: String
    @State private var picking = false
    @State private var combining: TranscriptSelection?
    @State private var sampleLevels: [Float] = []
    @State private var showingInfo = false
    @Environment(\.dynamicTypeSize) private var type
    @FocusState private var searching: Bool
    @ScaledMetric private var column = 330

    private var isBusy: Bool { journal.recording != nil || journal.preparing }
    private var idleForReminder: Bool {
        !isBusy && !picking && !showingInfo && !searching && query.isEmpty && combining == nil
            && journal.path.isEmpty && journal.message == nil && journal.interruptedBatch == nil
            && journal.checkingFiles == nil && journal.importing == nil && journal.unsaved.isEmpty
            && journal.recognizing == nil && journal.queue.isEmpty
    }
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var shown: [Entry] {
        let search = TranscriptIndex.Phrase(term)
        let items = term.isEmpty ? journal.entries : journal.entries.filter { search.matches($0) }
        return items.filter { $0.bookmarked == true } + items.filter { $0.bookmarked != true }
    }

    var body: some View {
        GeometryReader { space in
            let wide = space.size.width > 2 * column + 48 && !type.isAccessibilitySize
            if wide {
                HStack(alignment: .top, spacing: 20) {
                    ScrollView { capture }.frame(maxWidth: column + 30)
                    ScrollView { library }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if !searching || isBusy { capture }
                        if journal.recording == nil { library }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background(Stage.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .modifier(SupportReminder(idle: idleForReminder))
        .sheet(isPresented: $showingInfo) { AboutBeebo() }
        .sheet(item: $combining) { selection in CombineTranscripts(selection) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                guard !urls.isEmpty else { return }
                query = ""
                Task { await journal.importFiles(urls) }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    journal.message = "Couldn’t open the selected audio. Try choosing a local file."
                }
            }
        }
        .onChange(of: journal.entries.isEmpty) {
            if journal.entries.isEmpty {
                query = ""
                searching = false
            }
        }
    }

    private var capture: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let recorder = journal.recording {
                RecordingDeck(journal: journal, recorder: recorder)
            } else {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Beebo")
                            .font(.system(.largeTitle, design: .rounded, weight: .black))
                            .accessibilityAddTraits(.isHeader)
                        Text("Offline voice notes")
                            .font(.subheadline).foregroundStyle(.white.opacity(0.79))
                    }
                    Spacer(minLength: 0)
                    if !type.isAccessibilitySize {
                        Image("Mascot").resizable().scaledToFit()
                            .frame(width: 82, height: 88)
                            .accessibilityHidden(true)
                    }
                    Button("About Beebo", systemImage: "info.circle") { showingInfo = true }
                        .labelStyle(.iconOnly).font(.title3).frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("about")
                        .disabled(isBusy)
                }
                .foregroundStyle(.white)
                .tint(.white)
                if let check = journal.checkingFiles {
                    ProgressView("Checking file \(check.index) of \(check.count)")
                        .tint(Stage.honey)
                    Button("Cancel", action: journal.stopImporting)
                        .buttonStyle(DeckButton())
                        .accessibilityIdentifier("cancel-check")
                } else if let progress = journal.importing {
                    ProgressView("Importing \(progress.index) of \(progress.count)", value: Double(progress.index - 1), total: Double(progress.count))
                        .tint(Stage.honey)
                    if progress.index < progress.count {
                        Button("Pause after this file", action: journal.stopImporting)
                            .buttonStyle(DeckButton())
                            .accessibilityIdentifier("pause-import")
                    }
                } else if journal.preparing {
                    ProgressView("Preparing audio…")
                        .tint(Stage.honey)
                        .frame(maxWidth: .infinity, minHeight: 54)
                } else {
                    if let batch = journal.interruptedBatch {
                        ImportRecovery(batch: batch) { Task { await journal.dismissImport() } }
                    }
                    let stack = type.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                    stack {
                        Button("Record", systemImage: "mic.fill") {
                            query = ""
                            searching = false
                            Task { await journal.start() }
                        }
                        .buttonStyle(DeckButton(primary: true))
                        .accessibilityHint("Start recording a voice note.")
                        .accessibilityIdentifier("record")
                        if let batch = journal.interruptedBatch {
                            Button(batch.remaining.isEmpty ? "Done" : "Continue", systemImage: "tray.and.arrow.down") {
                                searching = false
                                query = ""
                                Task { await journal.resumeImport() }
                            }
                            .buttonStyle(DeckButton())
                            .accessibilityIdentifier("resume-import")
                        } else {
                            Button("Import", systemImage: "square.and.arrow.down") {
                                searching = false
                                picking = true
                            }
                            .buttonStyle(DeckButton())
                            .accessibilityHint("Choose one or more audio files.")
                            .accessibilityIdentifier("import")
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(17)
        .background(Stage.deck, in: .rect(cornerRadius: 28))
        .foregroundStyle(.white)
    }

    private var library: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Notebook").font(Stage.heading).accessibilityAddTraits(.isHeader)
                Spacer()
                if journal.entries.lazy.filter({ $0.hasText && !journal.isProcessing($0.id) }).prefix(2).count >= 2 {
                    Button("Combine", systemImage: "doc.on.doc") {
                        searching = false
                        combining = TranscriptSelection(journal.entries.filter { !journal.isProcessing($0.id) })
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityLabel("Combine transcripts")
                    .accessibilityIdentifier("combine")
                } else if !journal.entries.isEmpty {
                    Text("\(journal.entries.count)").font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary).accessibilityLabel("Notes, \(journal.entries.count)")
                }
            }
            if journal.entries.isEmpty {
                sample
            } else {
                searchField
                let items = shown
                if items.isEmpty { ContentUnavailableView.search(text: term) }
                ForEach(items) { entry in
                    NavigationLink(value: entry.id) {
                        NoteRow(entry: entry, journal: journal, term: term)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("open-note")
                    .contextMenu {
                        Button(entry.bookmarked == true ? "Unpin" : "Pin", systemImage: entry.bookmarked == true ? "pin.slash" : "pin") {
                            journal.bookmark(entry.id)
                        }
                    }
                }
            }
        }
        .disabled(isBusy)
        .padding(.bottom, 20)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Search notes and transcripts", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($searching)
                    .submitLabel(.search)
                    .accessibilityIdentifier("search")
                if !query.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") { query = "" }
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }
            }
            .frame(minHeight: 48)
            .padding(.horizontal, 12)
            .background(Stage.panel, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).stroke(.secondary.opacity(0.25)) }
            if searching {
                Button("Done") { searching = false }
                    .frame(minHeight: 44)
            }
        }
    }

    private var sample: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your first voice note").font(Stage.headline)
            Text("Try a six-second recording. Tap the timestamp to hear the words as you read.")
                .font(.subheadline).foregroundStyle(.secondary)
            if !sampleLevels.isEmpty {
                WaveTrack(samples: sampleLevels, progress: 1, tint: Stage.accent)
                    .frame(height: 38)
            }
            Button { journal.trySample() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.largeTitle).foregroundStyle(Stage.honey).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Try a sample").font(Stage.headline)
                        Text("Community garden · 0:06").font(.caption)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
                .padding(14)
                .foregroundStyle(.white)
                .background(Stage.ink, in: .rect(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Try a sample")
            .accessibilityIdentifier("sample")
        }
        .padding(18)
        .background(Stage.wash, in: .rect(cornerRadius: 22))
        .task {
            guard sampleLevels.isEmpty, let file = Bundle.main.url(forResource: "Garden", withExtension: "wav"),
                  let levels = try? await AudioEnvelope.shared.read(file), !Task.isCancelled else { return }
            sampleLevels = levels
        }
    }
}
