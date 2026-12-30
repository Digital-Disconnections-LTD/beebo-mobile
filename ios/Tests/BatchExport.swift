// Native host test. Production imports, speech, metadata and transcript selection.
// No mic. The CLI supplies its own Garden fixture and a temporary app container.
import Foundation
import AVFoundation

@main struct BatchExport {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let base = Entry.folder
        precondition(CommandLine.arguments.contains("-DuoDemo"))
        precondition(base.path.hasPrefix(URL.temporaryDirectory.path))
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            try? fm.removeItem(at: folder)
            try? fm.removeItem(at: base)
        }
        let garden = URL(fileURLWithPath: CommandLine.arguments.last!)
        let a = folder.appending(path: "A project.wav")
        let b = folder.appending(path: "B silence.wav")
        let c = folder.appending(path: "C follow up.wav")
        try fm.copyItem(at: garden, to: a)
        try fm.copyItem(at: garden, to: c)
        try silence(b)
        let book = Journal()
        precondition(book.entries.isEmpty && book.recording == nil)
        await book.importFiles([a,b,c])
        let limit = ContinuousClock.now + .seconds(120)
        while book.recognizing != nil || !book.queue.isEmpty {
            precondition(ContinuousClock.now < limit, "The third file never got its turn")
            try await Task.sleep(for: .milliseconds(20))
        }
        precondition(book.failedImports.isEmpty && book.interruptedBatch == nil)
        precondition(book.entries.count == 3 && book.path.isEmpty && book.recording == nil)
        let entries = Dictionary(uniqueKeysWithValues: book.entries.map { ($0.title, $0) })
        let first = entries["A project"]!, middle = entries["B silence"]!, last = entries["C follow up"]!
        precondition(first.hasTiming && !middle.hasText && last.hasTiming)
        precondition(book.failures[middle.id] != nil && book.failures.count == 1)
        precondition(middle.pendingTranscription != true && !book.isProcessing(middle.id))
        let before = try Data(contentsOf: b)
        let after = try Data(contentsOf: middle.audio)
        precondition(before == after && book.loadPlayer(for: middle.id) != nil)
        book.edit(first.id, field: \.notes, to: "PRIVATE")
        var choice = TranscriptSelection(book.entries.filter { !book.isProcessing($0.id) })
        precondition(choice.items.count == 2 && choice.combined == nil)
        choice.toggle(last.id)
        choice.toggle(middle.id)
        precondition(choice.order == [last.id] && choice.combined == nil)
        choice.toggle(first.id)
        let wanted = "1. C follow up\n\n\(last.transcript)\n\n\n2. A project\n\n\(first.transcript)"
        precondition(choice.combined == wanted && !wanted.contains("PRIVATE"))
        let fresh = Journal()
        precondition(fresh.entries.count == 3 && fresh.recognizing == nil)
        precondition(fresh.entries.contains { $0.id == first.id && $0.notes == "PRIVATE" })
        precondition(fresh.entries.contains { $0.id == middle.id && !$0.hasText })
        precondition(fresh.entries.contains { $0.id == last.id && $0.hasTiming })
        print("Three playable imports. Silent B remains playable. A and C have timed speech, C then A combine without memos. All three reopen.")
    }

    private static func silence(_ url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 80_000)!
        buffer.frameLength = 80_000
        buffer.floatChannelData![0].update(repeating: 0, count: Int(buffer.frameLength))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }
}
