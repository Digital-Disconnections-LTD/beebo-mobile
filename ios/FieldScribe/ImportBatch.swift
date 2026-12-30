import AVFoundation
import CryptoKit
import Foundation

/// A receipt for a user-selected import. Only *uncommitted* files need access
/// bookmarks. The receipt lives under the protected, backup-excluded notebook.
/// It never contains audio or a request to activate the microphone.
struct ImportBatch: Codable, Sendable {
    /// A destination problem can affect the entire batch. Leave the
    /// current file at the head of the queue, even after a failed checkpoint.
    struct Storage: Error {}

    struct Item: Codable, Sendable, Identifiable {
        let id: UUID
        let filename: String
        let bytes: Int?
        private let bookmark: Data?
        private let fingerprint: Data?

        init(_ url: URL) {
            id = UUID()
            filename = url.lastPathComponent
            guard url.isFileURL, Entry.validExtension(url.pathExtension),
                  !Task.isCancelled else {
                bytes = nil
                bookmark = nil
                fingerprint = nil
                return
            }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let values = try? Self.localFile(url)
            bytes = values?.fileSize
            if let size = values?.fileSize, size > 0 {
                // Bind the selection to the bytes, not just a name, size and
                // timestamp. A provider may replace a file in place.
                fingerprint = try? Self.coordinated(url) { local in
                    try Self.digest(local, size: size)
                }
                bookmark = try? url.bookmarkData(options: .minimalBookmark,
                                                 includingResourceValuesForKeys: nil, relativeTo: nil)
            } else {
                fingerprint = nil
                bookmark = nil
            }
        }

        private static func localFile(_ url: URL) throws -> URLResourceValues {
            let fields = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                                                         .isUbiquitousItemKey,
                                                         .ubiquitousItemDownloadingStatusKey])
            guard fields.isRegularFile == true, fields.isSymbolicLink != true,
                  fields.isUbiquitousItem != true || fields.ubiquitousItemDownloadingStatus == .current
                    || fields.ubiquitousItemDownloadingStatus == .downloaded,
                  let size = fields.fileSize, size > 0 else { throw CocoaError(.fileReadCorruptFile) }
            return fields
        }

        private static func coordinated<T>(_ url: URL, _ read: (URL) throws -> T) throws -> T {
            #if os(iOS)
            let coordinator = NSFileCoordinator(filePresenter: nil)
            var failure: NSError?
            var outcome: Result<T, Error>?
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { local in
                outcome = Result { try read(local) }
            }
            if let failure { throw failure }
            guard let outcome else { throw CocoaError(.fileReadUnknown) }
            return try outcome.get()
            #else
            return try read(url)
            #endif
        }

        // Stream long recordings in fixed-size blocks. The same read that
        // copies the bytes also checks them against the original selection.
        private static func digest(_ url: URL, size: Int, writing output: FileHandle? = nil) throws -> Data {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hash = SHA256()
            var remaining = size
            while remaining > 0 {
                try Task.checkCancellation()
                // FileHandle may keep every NSData alive until the outer task
                // drains. Bound the importer's working set to one input block.
                try autoreleasepool {
                    guard let block = try handle.read(upToCount: min(remaining, 524_288)), !block.isEmpty
                    else { throw CocoaError(.fileReadCorruptFile) }
                    remaining -= block.count
                    hash.update(data: block)
                    if let output {
                        do { try output.write(contentsOf: block) }
                        catch { throw Storage() }
                    }
                }
            }
            guard try (handle.read(upToCount: 1) ?? Data()).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            return Data(hash.finalize())
        }

        private var suffix: String { (filename as NSString).pathExtension }
        private var note: Entry {
            let name = (filename as NSString).deletingPathExtension
            return Entry(id: id, title: name.isEmpty ? "Voice note" : name, fileExtension: suffix)
        }

        private var staging: URL {
            Entry.folder.appending(path: ".beebo-import-" + id.uuidString + ".part")
        }

        private func copy(_ url: URL, to destination: URL) throws {
            guard url.isFileURL, url.lastPathComponent == filename, let bytes, let fingerprint else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard try Self.localFile(url).fileSize == bytes else { throw CocoaError(.fileReadCorruptFile) }
            let files = FileManager.default
            let output: FileHandle
            do {
                if files.fileExists(atPath: staging.path) { try files.removeItem(at: staging) }
                try Data().write(to: staging, options: [.withoutOverwriting, .completeFileProtection])
                output = try FileHandle(forWritingTo: staging)
            } catch {
                discardPartial()
                throw Storage()
            }
            defer {
                try? output.close()
                discardPartial()
            }
            let result = try Self.coordinated(url) { local in
                guard try Self.localFile(local).fileSize == bytes else { throw CocoaError(.fileReadCorruptFile) }
                return try Self.digest(local, size: bytes, writing: output)
            }
            guard result == fingerprint else { throw CocoaError(.fileReadCorruptFile) }
            try Task.checkCancellation()
            do {
                try output.synchronize()
                try output.close()
                guard try staging.resourceValues(forKeys: [.fileSizeKey]).fileSize == bytes else { throw Storage() }
                try files.moveItem(at: staging, to: destination)
            } catch { throw Storage() }
        }

        private func reopen() throws -> URL {
            guard let bookmark else { throw CocoaError(.fileReadNoPermission) }
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                              relativeTo: nil, bookmarkDataIsStale: &stale)
            guard !stale else { throw CocoaError(.fileReadUnknown) }
            return url
        }

        func materialize(from source: URL?, automatic: Bool = true) throws -> Entry {
            guard Entry.validExtension(suffix) else { throw CocoaError(.fileReadCorruptFile) }
            var item = note
            let files = FileManager.default
            guard !files.fileExists(atPath: item.metadata.path) else { throw Storage() }
            if !files.fileExists(atPath: item.audio.path) {
                let url = try source ?? reopen()
                try copy(url, to: item.audio)
            } else {
                // Crash between the atomic audio move and metadata creation.
                guard source == nil, try matchesSavedCopy() else { throw Storage() }
            }
            do {
                let audio = try AVAudioFile(forReading: item.audio)
                let seconds = Double(audio.length) / audio.processingFormat.sampleRate
                guard seconds.isFinite, seconds > 0 else { throw CocoaError(.fileReadCorruptFile) }
                item.duration = seconds
            } catch {
                // A locked phone can make a just-saved recording unreadable.
                guard files.isReadableFile(atPath: item.audio.path) else { throw Storage() }
                do { try files.removeItem(at: item.audio) }
                catch { throw Storage() }
                throw error
            }
            item.pendingTranscription = automatic ? true : nil
            do { try item.save() }
            catch { throw Storage() }  // Retain the complete private copy for Continue.
            return item
        }

        private func matchesSavedCopy() throws -> Bool {
            guard let bytes, bytes > 0, let fingerprint,
                  try Self.localFile(note.audio).fileSize == bytes else { return false }
            return try Self.digest(note.audio, size: bytes) == fingerprint
        }

        func discardUnfinished() throws {
            discardPartial()
            guard hasUnindexedAudio, try matchesSavedCopy() else { return }
            try FileManager.default.removeItem(at: note.audio)
        }

        var hasUnindexedAudio: Bool {
            guard Entry.validExtension(suffix), bytes != nil else { return false }
            let files = FileManager.default
            return files.fileExists(atPath: note.audio.path) && !files.fileExists(atPath: note.metadata.path)
        }

        func discardPartial() {
            try? FileManager.default.removeItem(at: staging)
        }
    }

    static var receipt: URL { Entry.folder.appending(path: ".beebo-import.plist") }

    let total: Int
    private(set) var remaining: [Item]
    private(set) var failures: [String] = []
    var handled: Int { total - remaining.count }
    var saved: Int { handled - failures.count }

    init(urls: [URL]) {
        total = urls.count
        remaining = urls.map(Item.init)
    }

    init(items: [Item]) {
        total = items.count
        remaining = items
    }

    mutating func complete(_ item: Item, saved: Bool) {
        guard remaining.first?.id == item.id else { return }
        if !saved { failures.append(item.filename) }
        remaining.removeFirst()
    }

    func persist() throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(self).write(to: Self.receipt, options: [.atomic, .completeFileProtection])
    }

    private static func read() throws -> Self? {
        guard FileManager.default.fileExists(atPath: receipt.path) else { return nil }
        let batch = try PropertyListDecoder().decode(Self.self, from: Data(contentsOf: receipt))
        guard batch.total > 0, batch.remaining.count <= batch.total,
              batch.failures.count <= batch.handled,
              Set(batch.remaining.map(\.id)).count == batch.remaining.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return batch
    }

    // Never remove the only on-disk proof that an item was consumed while
    // an older receipt can still cause it to be imported a second time.
    static func acknowledgeBeforeDelete(_ id: UUID) throws {
        guard var batch = try read(), batch.remaining.contains(where: { $0.id == id }) else { return }
        batch.remaining.removeAll { $0.id == id }
        if batch.remaining.isEmpty && batch.failures.isEmpty { try batch.forget() }
        else { try batch.persist() }
    }

    static func load(notes: inout [Entry], automatic: Bool = true) throws -> Self? {
        guard var batch = try read() else { return nil }
        var committed = Set(notes.map(\.id))
        for item in batch.remaining {
            item.discardPartial()
            // Large recordings wait until Continue can validate them off the
            // main thread. Never hash hours of audio at app launch.
            if !committed.contains(item.id), item.hasUnindexedAudio, (item.bytes ?? .max) <= 8_388_608,
               let saved = try? item.materialize(from: nil, automatic: automatic) {
                notes.insert(saved, at: 0)
                committed.insert(saved.id)
            }
        }
        // The last per-file metadata write can beat the receipt checkpoint.
        let previous = batch.remaining.count
        batch.remaining.removeAll { committed.contains($0.id) }
        // This is an older, readable receipt. If the disk is full or locked,
        // keep the reconciled queue in memory. It still blocks a replacement,
        // and a fresh launch can skip the same committed IDs again.
        do {
            if batch.remaining.isEmpty && batch.failures.isEmpty {
                try batch.forget()
                return nil
            }
            if batch.remaining.count != previous { try batch.persist() }
        } catch {
            return batch
        }
        return batch
    }

    func forget() throws {
        for item in remaining { try item.discardUnfinished() }
        do { try FileManager.default.removeItem(at: Self.receipt) }
        catch CocoaError.fileNoSuchFile { }
    }
}
