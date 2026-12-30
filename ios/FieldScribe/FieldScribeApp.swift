import AVFoundation
import SwiftUI

@main struct FieldScribeApp: App {
    @State private var journal = Journal()
    @State private var query = ""
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            @Bindable var book = journal
            NavigationStack(path: $book.path) {
                Notebook(journal: journal, query: $query)
                    .navigationDestination(for: UUID.self) { id in
                        NoteDestination(id: id, journal: journal, search: $query)
                    }
            }
            .tint(Stage.accent)
            .alert("Beebo", isPresented: noticeVisible) {
                if journal.canOpenMicrophoneSettings, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("Open Settings") {
                        journal.dismissMessage()
                        UIApplication.shared.open(url)
                    }
                }
                Button("OK", role: .cancel) { journal.dismissMessage() }
            } message: { Text(journal.message ?? "") }
            .onChange(of: phase) {
                if phase == .background { journal.stop(interrupted: true) }
                if !journal.unsaved.isEmpty { journal.retryEdits() }
                updateIdleTimer()
            }
            .onChange(of: journal.recording != nil) { updateIdleTimer() }
            .onChange(of: journal.paused) { updateIdleTimer() }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
                .receive(on: DispatchQueue.main)) { event in
                if let type = event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                   type == AVAudioSession.InterruptionType.began.rawValue {
                    journal.stop(interrupted: true)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
                .receive(on: DispatchQueue.main)) { _ in journal.stop(interrupted: true) }
        }
    }

    private var noticeVisible: Binding<Bool> {
        Binding(get: { journal.message != nil }, set: { if !$0 { journal.dismissMessage() } })
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = phase == .active && journal.recording != nil && !journal.paused
    }
}

// Keep the navigation value stable while observing the live entry. Timed
// text, edits and undo can change after the destination has been pushed.
private struct NoteDestination: View {
    let id: UUID
    let journal: Journal
    // Read the current search when the destination opens, even if the
    // navigation stack registered its destination before the user typed.
    @Binding var search: String

    var body: some View {
        if let item = journal.entries.first(where: { $0.id == id }) {
            Editor(entry: item, journal: journal, search: search)
        }
    }
}
