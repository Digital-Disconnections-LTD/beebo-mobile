import AVFoundation
import Foundation
import Observation

/// Exercise the normal receipt format, AVAudioFile, real file permissions,
/// asynchronous transcription handoff and the exact local delete operation.
@main @MainActor
struct ImportIntegrity {
    static let files = FileManager.default

    static func main() async throws {
        let root = Entry.folder
        precondition(CommandLine.arguments.contains("-DuoDemo"))
        precondition(root.path.hasPrefix(URL.temporaryDirectory.path))
        let isolation = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: isolation, withIntermediateDirectories: false)
        defer {
            try? files.removeItem(at: root)
            try? files.removeItem(at: isolation)
        }
        let source = URL(fileURLWithPath: CommandLine.arguments.last!)
        let bytes = try Data(contentsOf: source)
        let a = isolation.appending(path: "Maple.wav")
        let b = isolation.appending(path: "Elm.wav")
        var other = bytes
        other[other.count - 23] ^= 0x02
        try bytes.write(to: a)
        try other.write(to: b)
        _ = try Entry.load()

        try await storage(a, b)
        try await coldCheckpoint(a, b)
        try await pauseAfterFile(a, b)
        try await interrupted(a, b)
        try await changed(a, replacement: other, original: bytes)
        try await deletion(a, b)
        try await userStop(a, b)
        try await interruptedPreparation(a)
        let first = try Data(contentsOf: a), second = try Data(contentsOf: b)
        precondition(first == bytes && second == other && AVAudioRecorder.attempts == 0)
        precondition(!files.fileExists(atPath: ImportBatch.receipt.path))
        let inventory = try files.contentsOfDirectory(atPath: root.path)
        precondition(inventory.isEmpty)
        print("Import integrity, storage retry, replay, deletion, cold checkpoint refusal, pause after file, manual stop and source identity passed.")
    }

    private static func storage(_ a: URL, _ b: URL) async throws {
        let queue = ImportBatch(urls: [a,b])
        try queue.persist()
        let book = Journal(automatic: false)
        let root = Entry.folder
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        precondition(!files.isWritableFile(atPath: root.path))
        await book.resumeImport()
        precondition(book.interruptedBatch?.remaining.map(\.id) == queue.remaining.map(\.id))
        precondition(book.entries.isEmpty && book.failedImports.isEmpty)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        book.dismissMessage()
        await book.resumeImport()
        precondition(book.entries.map(\.id) == queue.remaining.reversed().map(\.id))
        precondition(book.failedImports.isEmpty && book.interruptedBatch == nil)
        for entry in book.entries { book.delete(entry) }
    }

    private static func interrupted(_ a: URL, _ b: URL) async throws {
        let queue = ImportBatch(urls: [a, b])
        try queue.persist()
        let first = Entry.folder.appending(path: queue.remaining[0].id.uuidString + ".wav")
        try files.copyItem(at: a, to: first)
        let book = Journal(recognize: { url, _ in
            OfflineTranscript(cues: [SpeechCue(start: 0, end: 1, text: url.lastPathComponent)])
        })
        precondition(book.entries.map(\.id) == [queue.remaining[0].id])
        await book.resumeImport()
        for _ in 0..<300 where book.recognizing != nil { try await Task.sleep(for: .milliseconds(10)) }
        precondition(book.entries.count == 2 && book.failures.isEmpty)
        for entry in book.entries {
            precondition(entry.transcript == entry.audio.lastPathComponent && entry.pendingTranscription == nil)
        }
        let reopened = Journal()
        precondition(reopened.entries == book.entries && reopened.recognizing == nil)
        for entry in reopened.entries { reopened.delete(entry) }
    }

    private static func changed(_ url: URL, replacement: Data, original: Data) async throws {
        let modified = Date(timeIntervalSince1970: 1_600_000_000)
        try files.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        let batch = ImportBatch(urls: [url])
        try batch.persist()
        let handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: replacement)
        try handle.close()
        try files.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        let properties = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        precondition(properties.fileSize == original.count && properties.contentModificationDate == modified)
        let book = Journal(automatic: false)
        await book.resumeImport()
        precondition(book.failedImports == [url.lastPathComponent] && book.entries.isEmpty)
        precondition(book.interruptedBatch == nil)
        try original.write(to: url)
    }

    private static func deletion(_ a: URL, _ b: URL) async throws {
        let batch = ImportBatch(urls: [a, b])
        try batch.persist()
        let first = try batch.remaining[0].materialize(from: a, automatic: false)
        let book = Journal(automatic: false)
        precondition(book.entries == [first] && book.interruptedBatch?.saved == 1)
        // Model a lagging receipt even when the notebook was opened correctly.
        try batch.persist()
        book.delete(first)
        precondition(book.entries.isEmpty)
        let reopened = Journal(automatic: false)
        precondition(reopened.interruptedBatch?.remaining.map(\.id) == [batch.remaining[1].id])
        await reopened.resumeImport()
        precondition(reopened.entries.map(\.id) == [batch.remaining[1].id])
        precondition(!files.fileExists(atPath: first.audio.path))
        for entry in reopened.entries { reopened.delete(entry) }
    }

    private static func userStop(_ a: URL, _ b: URL) async throws {
        let batch = ImportBatch(urls: [a, b])
        _ = try batch.remaining[0].materialize(from: a)
        _ = try batch.remaining[1].materialize(from: b)
        let book = Journal(recognize: { _, _ in
            try await Task.sleep(for: .seconds(10))
            throw CancellationError()
        })
        precondition(book.recognizing != nil && book.queue.count == 1)
        let queued = book.queue[0]
        book.edit(queued, field: \.transcript, to: "Typed by hand")
        book.cancel()
        let reopened = Journal()
        precondition(reopened.recognizing == nil && reopened.queue.isEmpty)
        precondition(reopened.entries.first(where: { $0.id == queued })?.transcript == "Typed by hand")
        for entry in reopened.entries { reopened.delete(entry) }
    }

    // Loading consumed A may have to rewrite a stale receipt before resuming B.
    // Leave it readable but deny both replacement and unlink on this launch.
    private static func coldCheckpoint(_ a: URL, _ b: URL) async throws {
        let root = Entry.folder
        for urls in [[a, b, a], [a]] {
            let batch = ImportBatch(urls: urls)
            try batch.persist()
            let ids = batch.remaining.map(\.id)
            let first = try batch.remaining[0].materialize(from: a, automatic: false)
            let olderReceipt = try Data(contentsOf: ImportBatch.receipt)
            try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
            defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
            precondition(!files.isWritableFile(atPath: root.path))
            let restored = Journal(automatic: false)
            precondition(restored.entries == [first])
            precondition(restored.interruptedBatch?.remaining.map(\.id) == Array(ids.dropFirst()),
                         "The unreadjusted receipt must not hide the pending files")
            precondition(restored.interruptedBatch?.saved == 1)
            let reopened = Journal(automatic: false)
            precondition(reopened.interruptedBatch?.remaining.map(\.id) == Array(ids.dropFirst()))
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            // A new selection must not replace even the stale receipt.
            await reopened.importFiles([b])
            let original = try Data(contentsOf: ImportBatch.receipt)
            precondition(original == olderReceipt && reopened.entries == [first])
            reopened.dismissMessage()
            await reopened.resumeImport()
            precondition(reopened.entries.map(\.id) == Array(ids.reversed()))
            precondition(reopened.interruptedBatch == nil && !files.fileExists(atPath: ImportBatch.receipt.path))
            let finished = Journal(automatic: false)
            precondition(Set(finished.entries.map(\.id)) == Set(ids) && finished.entries.count == urls.count)
            for entry in finished.entries { finished.delete(entry) }
        }
    }

    private static func pauseAfterFile(_ a: URL, _ b: URL) async throws {
        let batch = ImportBatch(urls: [a,b,a])
        try batch.persist()
        let ids = batch.remaining.map(\.id)
        let journal = Journal(automatic: false)
        // The first progress update comes after the guard for file one.
        // A one-shot observer avoids a race against a fast local file copy.
        withObservationTracking {
            _ = journal.importing
        } onChange: {
            MainActor.assumeIsolated { journal.stopImporting() }
        }
        await journal.resumeImport()
        precondition(journal.entries.map(\.id) == [ids[0]] && journal.importing == nil)
        precondition(journal.interruptedBatch?.remaining.map(\.id) == Array(ids.dropFirst()))
        let next = Journal(automatic: false)
        precondition(next.interruptedBatch?.remaining.map(\.id) == Array(ids.dropFirst()))
        await next.resumeImport()
        precondition(next.entries.map(\.id) == Array(ids.reversed()) && next.interruptedBatch == nil)
        for entry in next.entries { next.delete(entry) }
    }

    private static func interruptedPreparation(_ source: URL) async throws {
        let book = Journal(automatic: false)
        let job = Task { await book.importFiles(Array(repeating: source, count: 16)) }
        while book.checkingFiles == nil && book.entries.isEmpty { await Task.yield() }
        book.stopImporting()
        await job.value
        precondition(book.checkingFiles == nil && !book.preparing && book.entries.isEmpty)
        precondition(book.interruptedBatch == nil && !files.fileExists(atPath: ImportBatch.receipt.path))
    }
}
