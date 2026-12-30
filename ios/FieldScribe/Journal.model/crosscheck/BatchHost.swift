// The temporary Journal copy calls these synchronous observers on the main actor. They
// sample real receipt bytes, metadata and the active queue. Only the fixtures, write
// permissions and public stop/retry commands influence the production control flow.
import Foundation

@MainActor final class BatchTrace {
    static var current: BatchTrace?

    private let files = FileManager.default
    private let names = ["A.wav", "B.wav", "C.wav"]
    private let urls: [URL]
    private let payloads: [Data]
    private let valid: [Bool]
    private let fault: String
    private let restart: String
    private var fired = false
    private var phase = "idle"
    private var items: [ImportBatch.Item] = []
    private var rows: [[Any]] = []

    init(_ script: [String], audio: Data) throws {
        precondition(script.count == 4 && script[1].count == 3)
        valid = script[1].map { $0 == "1" }
        fault = script[2]
        restart = script[3]
        let selected = Entry.folder.appending(path: "Selected audio", directoryHint: .isDirectory)
        try files.createDirectory(at: selected, withIntermediateDirectories: true)
        urls = names.map { selected.appending(path: $0) }
        payloads = valid.enumerated().map { offset, readable in
            if !readable { return Data("Not audio \(offset)".utf8) }
            // Distinct copies catch a swapped source even when two durations are identical.
            var data = audio
            data[data.count - 17] = UInt8(offset + 1)
            return data
        }
        for (url, data) in zip(urls, payloads) { try data.write(to: url) }
    }

    private func number(_ name: String) -> Int { names.firstIndex(of: name)! + 1 }

    private func identity(_ id: UUID) -> Int {
        guard let item = items.first(where: { $0.id == id }) else { preconditionFailure("Unknown UUID") }
        return number(item.filename)
    }

    private func ids(_ entries: [ImportBatch.Item]) -> [Int] {
        entries.map {
            let index = identity($0.id)
            precondition(index == number($0.filename))
            return index
        }
    }

    private func observe(_ action: String, _ stage: String, _ book: Journal, _ batch: ImportBatch? = nil) {
        let saved = Array((try! Entry.load()).reversed())
        let opened = Array(book.entries.reversed())
        let running = book.recognizing.map { [identity($0)] } ?? []
        let requests = running + book.queue.map { identity($0) }
        precondition(book.path.isEmpty && book.recording == nil)
        precondition(!running.isEmpty || book.queue.isEmpty)
        precondition(opened.allSatisfy { saved.contains($0) })
        for note in saved {
            let index = identity(note.id) - 1
            precondition(note.title + ".wav" == names[index] && valid[index])
            precondition(note.transcript.isEmpty && (note.duration ?? 0) > 0)
            let content = try! Data(contentsOf: note.audio)
            precondition(content == payloads[index])
        }
        var receipt = [[Int]]()
        if files.fileExists(atPath: ImportBatch.receipt.path) {
            let data = try! Data(contentsOf: ImportBatch.receipt)
            let disk = try! PropertyListDecoder().decode(ImportBatch.self, from: data)
            precondition(disk.total == urls.count)
            receipt = [ids(disk.remaining), disk.failures.map(number)]
        }
        if let batch {
            precondition(batch.total == urls.count && batch.saved == opened.count)
            if stage != "paused" { precondition(book.failedImports == batch.failures) }
        }
        let errors = stage == "dismissed" ? [] : (batch?.failures ?? book.failedImports).map(number)
        let pending = saved.filter { $0.pendingTranscription == true }.map { identity($0.id) }
        rows.append([[action, 0], "batch", stage, ids(items), ids(batch?.remaining ?? []), errors, receipt,
                     saved.map { identity($0.id) }, opened.map { identity($0.id) }, requests, pending])
        phase = stage
    }

    private func denyWrites(_ at: String) {
        guard !fired, fault == at else { return }
        fired = true
        try! files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: Entry.folder.path)
        precondition(!files.isWritableFile(atPath: Entry.folder.path))
    }

    func checking(_ book: Journal, _ selected: [ImportBatch.Item]) {
        items = selected
        let index = selected.count + 1
        precondition(book.checkingFiles?.index == index && book.checkingFiles?.count == urls.count)
        observe(selected.isEmpty ? "select" : "inspect", "checking", book)
        if fault == "stop\(index)" {
            fired = true
            book.stopImporting()
        }
    }

    func prepared(_ book: Journal, _ batch: ImportBatch) {
        items = batch.remaining
        precondition(Set(items.map(\.id)).count == urls.count && book.checkingFiles == nil)
        observe("inspect", "prepared", book)
        denyWrites("receipt")
    }

    func resumingEmpty(_ book: Journal, _ batch: ImportBatch) {
        if batch.remaining.isEmpty {
            precondition(phase == "paused")
            observe("resumeBatch", "checkpoint", book, batch)
        }
    }

    func copying(_ book: Journal, _ batch: ImportBatch) {
        precondition(book.importing?.index == batch.handled + 1 && book.importing?.count == urls.count)
        let action = phase == "paused" ? "resumeBatch" : (phase == "prepared" ? "receipt" : "checkpoint")
        observe(action, "copy", book, batch)
        denyWrites("storage\(batch.handled + 1)")
    }

    func indexed(_ book: Journal, _ batch: ImportBatch) {
        if fault == "pause" && !fired {
            fired = true
            book.stopImporting()
        }
        observe("materialize", "indexed", book, batch)
    }

    func handled(_ book: Journal, _ batch: ImportBatch, _ item: ImportBatch.Item) {
        let failed = batch.failures.last == item.filename
        precondition(failed != valid[number(item.filename) - 1])
        observe(failed ? "badFile" : "enroll", "checkpoint", book, batch)
        denyWrites("checkpoint\(batch.handled)")
    }

    private func returned(_ book: Journal) throws {
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: Entry.folder.path)
        precondition(!book.preparing && book.importing == nil && book.checkingFiles == nil)
        if let interrupted = book.interruptedBatch {
            let action = phase == "copy" ? "storage" : (fault == "pause" ? "pauseAfter" : "refuseCheckpoint")
            observe(action, "paused", book, interrupted)
        } else if phase == "checking" || phase == "prepared" {
            items = []
            observe(phase == "checking" ? "stopSelection" : "refuseReceipt", "idle", book)
        } else {
            precondition(phase == "checkpoint")
            observe("closeBatch", "done", book)
        }
    }

    private func notebook() -> Journal {
        Journal(recognize: { _, _ in
            // Enrollment is visible immediately. No worker can complete during the batch.
            try await Task.sleep(for: .seconds(60))
            throw CancellationError()
        })
    }

    func run() async throws -> [[Any]] {
        Self.current = self
        defer {
            Self.current = nil
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: Entry.folder.path)
        }
        var book = notebook()
        observe("init", "idle", book)
        await book.importFiles([])
        observe("emptyList", "idle", book)
        await book.importFiles(urls)
        try returned(book)
        precondition(fault == "none" || fired)
        if book.interruptedBatch != nil {
            await book.importFiles([urls[0]])
            precondition(book.message?.contains("earlier import") == true)
            observe("replaceBatch", "paused", book, book.interruptedBatch)
            book.dismissMessage()
            if restart == "reload" || restart == "locked" {
                let locked = restart == "locked"
                if locked {
                    try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: Entry.folder.path)
                    precondition(!files.isWritableFile(atPath: Entry.folder.path))
                }
                // Drop the previous owner without invoking Cancel, which would clear the disk flag.
                let prior = { [weak book] in book }
                let worker = book.observedJob
                book = notebook()
                precondition(prior() == nil)
                worker?.cancel()
                await worker?.value
                try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: Entry.folder.path)
                observe(locked ? "reloadDenied" : "reloadBatch",
                        book.interruptedBatch == nil ? "done" : "paused", book, book.interruptedBatch)
                if locked {
                    precondition(book.interruptedBatch != nil)
                    await book.importFiles([urls[2]])
                    precondition(book.message?.contains("earlier import") == true)
                    observe("replaceBatch", "paused", book, book.interruptedBatch)
                    book.dismissMessage()
                }
            }
            if restart == "dismiss" {
                try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: Entry.folder.path)
                precondition(!files.isWritableFile(atPath: Entry.folder.path))
                await book.dismissImport()
                precondition(book.interruptedBatch != nil)
                observe("dismissDenied", "paused", book, book.interruptedBatch)
                try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: Entry.folder.path)
                book.dismissMessage()
                await book.dismissImport()
                precondition(book.interruptedBatch == nil)
                observe("dismissBatch", "dismissed", book)
            }
            if book.interruptedBatch != nil {
                await book.resumeImport()
                try returned(book)
            }
        }
        if phase == "done" {
            observe("readBatch", "done", book)
            let accepted = valid.indices.filter { valid[$0] }.map { $0 + 1 }
            precondition(book.entries.reversed().map { identity($0.id) } == accepted)
        }
        precondition(phase == "idle" || phase == "done" || phase == "dismissed")
        for (url, original) in zip(urls, payloads) {
            let content = try Data(contentsOf: url)
            precondition(content == original)
        }
        let worker = book.observedJob
        for id in book.queue { book.cancel(id) }
        book.cancel()
        await worker?.value
        return rows
    }
}
