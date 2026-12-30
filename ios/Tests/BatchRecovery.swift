import AVFoundation
import Foundation

/// Four independent processes share one temporary notebook. A process exits
/// between real disk operations instead of invoking the app's cleanup path.
@main struct BatchRecovery {
    @MainActor static func main() async throws {
        let root = Entry.folder
        let files = FileManager.default
        let args = CommandLine.arguments
        precondition(args.contains("-DuoDemo") && root.path.hasPrefix(URL.temporaryDirectory.path))
        precondition(root.lastPathComponent.hasPrefix("BeeboUITest-"))
        let folder = URL.temporaryDirectory.appending(path: "Selected audio", directoryHint: .isDirectory)
        let names = ["Monday.wav", "Tuesday.wav", "Mercredi ☀.wav", "Invalid.wav", "Friday.wav"]
        let source = names.map { folder.appending(path: $0) }
        let recording = try Data(contentsOf: URL(fileURLWithPath: args.last!))
        switch args[1] {
        case "start":
            _ = try Entry.load()
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            for (i, url) in source.enumerated() {
                try (i == 3 ? Data([1,2]) : recording).write(to: url)
            }
            let queue = ImportBatch(urls: source)
            try queue.persist()
            let first = try queue.remaining[0].materialize(from: source[0])
            precondition(first.title == "Monday")
            // No checkpoint yet. Reopening must discover the committed note.
            _exit(79)
        case "next":
            let book = Journal(automatic: false)
            let queue = book.interruptedBatch!
            precondition(book.entries.map(\.title) == ["Monday"])
            precondition(queue.saved == 1 && queue.remaining.count == 4)
            // Relaunch must checkpoint the shortened queue without user action.
            let raw = try Data(contentsOf: ImportBatch.receipt)
            let saved = try PropertyListDecoder().decode(ImportBatch.self, from: raw)
            precondition(saved.remaining.map(\.filename) == Array(names.suffix(4)))
            // Simulate an atomic, verified audio move which beats the JSON save.
            try recording.write(to: root.appending(path: queue.remaining[0].id.uuidString + ".wav"))
            let partial = ".beebo-import-" + queue.remaining[1].id.uuidString + ".part"
            try recording.prefix(30).write(to: root.appending(path: partial))
            _exit(79)
        case "recover":
            let book = Journal(automatic: false)
            precondition(book.entries.count == 2 && book.interruptedBatch?.saved == 2)
            let remaining = book.interruptedBatch!.remaining
            precondition(remaining.map(\.filename) == Array(names.suffix(3)))
            let items = try files.contentsOfDirectory(atPath: root.path)
            precondition(!items.contains { $0.hasSuffix(".part") })
            // New selections cannot evict the previous receipt.
            await book.importAudio(source[0])
            precondition(book.interruptedBatch?.remaining.count == 3 && book.entries.count == 2)
            await book.resumeImport()
            precondition(book.interruptedBatch == nil)
            precondition(Set(book.entries.map(\.title)) == Set(["Monday", "Tuesday", "Mercredi ☀", "Friday"]))
            precondition(book.entries.count == 4 && book.failedImports == ["Invalid.wav"])
            precondition(book.message?.contains("4 of 5") == true)
            precondition(!files.fileExists(atPath: ImportBatch.receipt.path))
            for entry in book.entries {
                let copy = try Data(contentsOf: entry.audio)
                precondition(copy == recording && (entry.duration ?? 0) > 5)
            }
            let fresh = ImportBatch(urls: [source[0], source[2]])
            try fresh.persist()
            // Same name, different contents. Never pick up new audio silently.
            try (recording + Data([0])).write(to: source[0])
            _exit(79)
        case "finish":
            let book = Journal(automatic: false)
            precondition(book.entries.count == 4 && book.interruptedBatch?.remaining.count == 2)
            await book.resumeImport()
            precondition(book.failedImports == ["Monday.wav"])
            precondition(book.entries.count == 5)
            let pending = ImportBatch(urls: [source[1],source[4]])
            try pending.persist()
            let canceled = Journal(automatic: false)
            await canceled.dismissImport()
            precondition(canceled.interruptedBatch == nil && Journal().entries.count == 5)
            precondition(!files.fileExists(atPath: ImportBatch.receipt.path))
            for url in source { precondition(files.fileExists(atPath: url.path)) }
            let actual = try Data(contentsOf: source[1])
            precondition(actual == recording)
            precondition(AVAudioRecorder.attempts == 0)
            print("Four processes: two crash windows, partial copy, ordered resume, malformed middle, changed source and dismissal passed.")
        default: preconditionFailure("No test stage")
        }
    }
}
