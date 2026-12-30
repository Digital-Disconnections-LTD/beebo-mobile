import AVFoundation
import SwiftUI

struct Editor: View {
    enum Section: String, CaseIterable, Identifiable {
        case transcript = "Transcript", notes = "Notes"
        var id: String { rawValue }
    }
    let entry: Entry
    let journal: Journal
    let search: String
    @State private var player = VoicePlayback()
    @State private var deleting = false
    @State private var replacing = false
    @State private var useQuietRetry = false
    @State private var exporting = false
    @State private var section = Section.transcript
    @State private var finder = NoteFind()
    @State private var following = true
    @State private var compactPlayback = false
    @State private var initialSearch = true
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric private var columnWidth = 315
    @FocusState private var titleFocused: Bool

    private var title: Binding<String> {
        // Save each edit directly. An onChange callback can miss the last
        // character when someone leaves the editor immediately after typing.
        let id = entry.id
        return Binding(get: { journal.entries.first(where: { $0.id == id })?.title ?? entry.title },
                       set: { journal.edit(id, field: \.title, to: $0) })
    }

    var body: some View {
        GeometryReader { window in
            if window.size.width >= 2 * columnWidth + 56 && !type.isAccessibilitySize {
                HStack(alignment: .top, spacing: 22) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            heading
                            transport
                        }
                    }.frame(width: columnWidth)
                    scrollText(includePlayer: false)
                }
                .padding(.horizontal, 18)
            } else {
                scrollText(includePlayer: true).padding(.horizontal, 18)
            }
        }
        .background(Stage.paper.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Find", systemImage: "magnifyingglass") {
                    if finder.visible { finder.close() }
                    else { player.pause(); finder.show() }
                }
                .accessibilityIdentifier("find")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Export", systemImage: "square.and.arrow.up") {
                    player.pause()
                    dismissKeyboard()
                    exporting = true
                }
                    .labelStyle(.titleAndIcon)
                    .accessibilityIdentifier("export")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(entry.bookmarked == true ? "Unpin" : "Pin",
                           systemImage: entry.bookmarked == true ? "pin.slash" : "pin") {
                        journal.bookmark(entry.id)
                    }
                    Button("Rename", systemImage: "pencil") { titleFocused = true }
                    Button("Delete note", systemImage: "trash", role: .destructive) { deleting = true }
                } label: { Label("Note options", systemImage: "ellipsis.circle") }
                .accessibilityIdentifier("options")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
        .task(id: entry.id) {
            player.open(journal.loadPlayer(for: entry.id), entry: entry)
            if initialSearch {
                initialSearch = false
                let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
                if !term.isEmpty && TranscriptIndex.Phrase(term).matches(entry, includeTitle: false) {
                    finder.show(term)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)) { event in
            if let reason = event.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
               reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                player.pause()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main)) { event in
            if let type = event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               type == AVAudioSession.InterruptionType.began.rawValue {
                player.pause()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .receive(on: DispatchQueue.main)) { _ in
                player.open(journal.loadPlayer(for: entry.id), entry: entry)
            }
        .onChange(of: entry.cues) { player.updateTiming(entry) }
        .onChange(of: phase) { if phase != .active { player.pause() } }
        .onDisappear { player.close() }
        .sheet(isPresented: $exporting) {
            VoiceExport(entry: entry, audioAvailable: FileManager.default.isReadableFile(atPath: entry.audio.path))
        }
        .alert("Delete this note?", isPresented: $deleting) {
            Button("Delete", role: .destructive) {
                player.close()
                journal.delete(entry)
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The recording, transcript and notes will be removed from this iPhone.") }
        .confirmationDialog("Replace this transcript?", isPresented: $replacing, titleVisibility: .visible) {
            Button(useQuietRetry ? "Try quieter speech" : "Transcribe again") {
                if useQuietRetry { journal.tryQuietSpeech(entry.id) }
                else { journal.enqueue(entry.id) }
            }
        } message: {
            Text(entry.speakers == nil
                 ? "A new transcript will replace your edits once it’s saved. Your notes won’t change."
                 : "A new transcript will replace your edits and speaker names once it’s saved. Your notes won’t change.")
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                TextField("Voice note", text: title, axis: .vertical)
                    .font(.system(.title, design: .rounded, weight: .heavy))
                    .focused($titleFocused)
                    .lineLimit(1...3)
                    .accessibilityLabel("Title")
                    .accessibilityIdentifier("title")
                Button("Rename", systemImage: "pencil") { titleFocused = true }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            }
            Text(entry.created.formatted(date: .abbreviated, time: .shortened))
                .font(.subheadline).foregroundStyle(.secondary)
            if journal.unsaved.contains(entry.id) {
                Label("Changes haven’t been saved", systemImage: "exclamationmark.triangle")
                Button("Try saving again", action: journal.retryEdits)
                    .buttonStyle(.bordered).controlSize(.large)
            }
        }
    }

    private var transport: some View {
        PlaybackControls(player: player, entry: entry, journal: journal)
    }

    private func scrollText(includePlayer: Bool) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if includePlayer {
                        heading
                        transport.onScrollVisibilityChange(threshold: 0.2) { compactPlayback = !$0 }
                    }
                    Picker("View", selection: $section) {
                        ForEach(Section.allCases) { option in Text(option.rawValue).tag(option) }
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.large)
                    if section == .notes {
                        NoteWriting(entry: entry, journal: journal, notes: true, finder: finder).id("notes")
                    } else {
                        transcriptActions
                        if let cues = entry.cues, !cues.isEmpty {
                            ForEach(cues) { cue in
                                CueRow(cue: cue, id: entry.id, journal: journal, player: player,
                                       match: finder.match(in: cue), speaker: entry.speakers?[cue.start])
                                    .id(cue.id)
                            }
                        } else if !journal.isProcessing(entry.id) || entry.hasText {
                            NoteWriting(entry: entry, journal: journal, notes: false, finder: finder).id("transcript")
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .top, spacing: 0) {
                if finder.visible { FindPanel(finder: finder, entry: entry) }
            }
            .safeAreaInset(edge: .bottom) {
                if player.player != nil, compactPlayback && includePlayer && !finder.visible && (player.playing || player.time > 0) {
                    NowPlaying(player: player, onFollow: {
                        section = .transcript
                        following = true
                        if let current = player.cue { reader.scrollTo(current, anchor: .center) }
                    }, following: following)
                }
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting && player.playing { following = false }
            }
            .onChange(of: player.playing) {
                if player.playing {
                    following = true
                    if finder.visible { finder.close() }
                }
            }
            .onChange(of: player.cue) {
                if let current = player.cue, following && player.playing && section == .transcript && !finder.visible {
                    reader.scrollTo(current, anchor: .center)
                }
            }
            .task(id: finder.result) {
                guard let hit = finder.result else { return }
                section = hit.source == .notes ? .notes : .transcript
                await Task.yield()
                guard !Task.isCancelled && finder.result == hit else { return }
                if let start = hit.firstTime {
                    player.seek(start)
                    reader.scrollTo(start, anchor: .center)
                } else {
                    reader.scrollTo(hit.source == .notes ? "notes" : "transcript", anchor: .top)
                }
            }
            .accessibilityIdentifier("note-content")
        }
    }

    @ViewBuilder private var transcriptActions: some View {
        if journal.recognizing == entry.id {
            ProgressView("Transcribing on this iPhone", value: journal.progress)
                .accessibilityValue(journal.progress.formatted(.percent.precision(.fractionLength(0))))
            Button("Cancel transcription", systemImage: "stop.circle") { journal.cancel(entry.id) }
                .frame(minHeight: 44)
        } else if journal.queue.contains(entry.id) {
            Label("Waiting to transcribe", systemImage: "clock")
            Button("Remove from queue") { journal.cancel(entry.id) }.frame(minHeight: 44)
        } else {
            if journal.canTryQuietSpeech(entry.id) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Beebo couldn’t pick out a voice.")
                        .font(.callout.weight(.medium))
                    Text("Boost soft voices for this pass. Your recording stays the same.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Try quieter speech", systemImage: "waveform.badge.plus") {
                        useQuietRetry = true
                        if entry.hasText || entry.beforeClean != nil || entry.speakers != nil { replacing = true }
                        else { journal.tryQuietSpeech(entry.id) }
                    }
                    .accessibilityIdentifier("quiet-retry")
                    .frame(minHeight: 44)
                }
            } else if let failure = journal.failures[entry.id] {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            let stack = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            stack {
                if entry.hasText || entry.beforeClean != nil {
                    Button(entry.beforeClean == nil ? "Clean" : "Undo Clean",
                           systemImage: entry.beforeClean == nil ? "wand.and.stars" : "arrow.uturn.backward") {
                        journal.clean(entry.id)
                    }
                    .accessibilityIdentifier("clean")
                    .frame(minHeight: 44)
                    if !type.isAccessibilitySize { Spacer(minLength: 2) }
                }
                Button(entry.hasText ? "Transcribe again" : "Transcribe", systemImage: "waveform") {
                    useQuietRetry = false
                    if entry.hasText || entry.beforeClean != nil || entry.speakers != nil { replacing = true }
                    else { journal.enqueue(entry.id) }
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("transcribe")
            }
            .font(.subheadline.weight(.semibold))
        }
    }

    private func dismissKeyboard() {
        titleFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
