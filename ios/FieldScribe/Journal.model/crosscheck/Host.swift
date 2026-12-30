// Swift host for TLC. Uses the target Journal, Entry and the project's recording double.
// A temporary source copy exposes task handles and observes import checkpoints.
import Foundation
import AVFoundation

actor Replies {
    var starts: [URL] = []
    var replies: [Int: CheckedContinuation<OfflineTranscript, Error>] = [:]
    var outstanding: [Int] { replies.keys.sorted() }

    func recognize(_ url: URL) async throws -> OfflineTranscript {
        starts.append(url)
        return try await withCheckedThrowingContinuation { replies[starts.count] = $0 }
    }

    func reject(_ index: Int) {
        replies.removeValue(forKey: index)!.resume(throwing: OfflineSpeech.Failure.noSpeech)
    }

    func finish(_ index: Int, valid: Bool) {
        let cue = SpeechCue(start: 0, end: valid ? 1 : -1, text: String(10 + index))
        replies.removeValue(forKey: index)!.resume(returning: .init(cues: [cue]))
    }
}

@MainActor private final class Run {
    let book: Journal
    let control: Replies
    let first: Entry
    let second: Entry
    let bytes: Data
    var identifiers = [UUID]()
    var tokens = [UUID]()
    var activeTasks = [Task<Void, Never>]()
    var firstRecorder: AVAudioRecorder?
    var firstDelegate: (any AVAudioRecorderDelegate)?
    var permitting: Task<Void, Never>?
    let capture: Bool
    let mode: String

    // A second real notebook origin. Prepare a timed user correction on a good import on
    // either side of a damaged file. These setup assertions precede the modeled job trace.
    static func imported(_ mode: String) async throws -> (Entry, Entry) {
        var book = Journal(automatic: false)
        let files = FileManager.default
        let source = AVAudioRecorder.source
        let bad = Entry.folder.appendingPathComponent("invalid.wav")
        try Data("unfinished".utf8).write(to: bad)
        let urls = [source, bad, source]
        switch mode {
        case "temporaryStorage", "droppedReceipt", "recoveredAudio", "dismissed":
            let queue = ImportBatch(urls: urls)
            try queue.persist()
            if mode == "recoveredAudio" {
                let saved = Entry.folder.appendingPathComponent(queue.remaining[0].id.uuidString + "." + source.pathExtension)
                try files.copyItem(at: source, to: saved)
            }
            if mode == "droppedReceipt" {
                _ = try queue.remaining[0].materialize(from: source, automatic: false)
            }
            book = Journal(automatic: false)
            if mode == "temporaryStorage" {
                try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: Entry.folder.path)
                await book.resumeImport()
                try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: Entry.folder.path)
                precondition(book.entries.isEmpty && book.failedImports.isEmpty && book.interruptedBatch?.remaining.count == 3)
            }
            if mode == "dismissed" {
                try files.copyItem(at: source, to: Entry.folder.appendingPathComponent(queue.remaining[0].id.uuidString + "." + source.pathExtension))
                await book.dismissImport()
                precondition(book.interruptedBatch == nil && book.entries.isEmpty)
                precondition(!files.fileExists(atPath: ImportBatch.receipt.path) && !queue.remaining[0].hasUnindexedAudio)
                await book.importFiles(urls)
            } else {
                if mode != "temporaryStorage" {
                    precondition(book.interruptedBatch?.remaining.count == 2 && book.entries.map(\.id) == [queue.remaining[0].id])
                    await book.importFiles([source])
                    precondition(book.entries.count == 1 && book.interruptedBatch?.remaining.count == 2)
                }
                await book.resumeImport()
                precondition(book.entries.map(\.id) == [queue.remaining[2].id, queue.remaining[0].id])
            }
        default:
            await book.importFiles(urls)
        }
        precondition(book.failedImports == ["invalid.wav"] && book.entries.count == 2)
        precondition(book.interruptedBatch == nil && book.checkingFiles == nil && !book.preparing)
        precondition(!files.fileExists(atPath: ImportBatch.receipt.path))
        try files.removeItem(at: bad)
        var left = book.entries[0]
        let right = book.entries[1]
        try left.accept(.init(cues: [.init(start: 0, end: 1, text: "Ship it Friday, no I mean Thursday.")]))
        try left.save()
        let editing = Journal(automatic: false)
        editing.clean(left.id)
        if mode == "named" {
            editing.nameSpeaker(left.id, at: 0, name: "Draft")
            editing.nameSpeaker(left.id, at: 0, name: nil)
            editing.nameSpeaker(left.id, at: 0, name: "North  Desk")
        }
        editing.clean(left.id)
        editing.mark(left.id, at: 1)
        editing.mark(left.id, at: 2)
        editing.mark(left.id, at: 1)
        editing.bookmark(left.id)
        editing.editCue(left.id, start: 0, text: "1")
        editing.edit(left.id, field: \.notes, to: "private-1")
        editing.edit(right.id, field: \.transcript, to: "2")
        editing.edit(right.id, field: \.notes, to: "private-2")
        let saved = try Entry.load()
        let first = saved.first { $0.id == left.id }!
        let second = saved.first { $0.id == right.id }!
        precondition(first.hasTiming && first.marks == [2] && first.bookmarked == true)
        if mode == "named" {
            precondition(first.speakerOptions == ["North Desk"] && first.exportText() == "1")
            precondition(first.rendered(.txt, includingNotes: true, includingSpeakers: true) == "[North Desk] 1\n\nprivate-1")
            precondition(first.rendered(.srt)?.contains("North Desk") == false)
            precondition(first.rendered(.srt, includingSpeakers: true)?.contains("[North Desk] 1") == true)
        }
        precondition(first.rendered(.srt)?.contains("private") == false && first.rendered(.vtt) != nil)
        return (first, second)
    }

    // Corrupt optional fields independently. Reload the actual metadata before releasing a worker.
    static func recovered(_ mode: String) async throws -> (Entry, Entry) {
        let (left, right) = try await imported(mode)
        guard ["damaged", "mismatched", "timingConflict"].contains(mode) else { return (left, right) }
        let bytes = try Data(contentsOf: left.metadata)
        var object = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        object["marks"] = [-1, 2, 2, 30]
        object["duration"] = 20
        object["beforeClean"] = ["text": "old", "cues": [["start": 4, "end": 5, "text": "old"]]]
        switch mode {
        case "damaged":
            object["cues"] = ["damaged"]
            object["beforeClean"] = "damaged"
        case "mismatched":
            object["cues"] = [["start": 0, "end": 1, "text": "not the saved text"]]
        case "timingConflict":
            break
        default: preconditionFailure(mode)
        }
        try JSONSerialization.data(withJSONObject: object).write(to: left.metadata, options: .atomic)
        var refused = false
        let retained = try Entry.load { refused = true }
        guard let note = retained.first(where: { $0.id == left.id }) else { preconditionFailure("Lost saved note") }
        precondition(!refused && retained.count == 2 && note.transcript == left.transcript)
        precondition(note.title == left.title && note.notes == left.notes && note.exportText() == "1")
        precondition(note.marks == [2] && note.bookmarked == true && note.beforeClean == nil)
        precondition(note.hasTiming == (mode == "timingConflict"))
        precondition((note.rendered(.srt) != nil) == note.hasTiming)
        return (note, right)
    }

    init(mode: String, bytes: Data, imported: (Entry, Entry)? = nil) throws {
        self.mode = mode
        let pending = mode == "auto"
        first = imported?.0 ?? Entry(title: "First", transcript: pending ? "" : "1", notes: "private-1",
                                     fileExtension: AVAudioRecorder.source.pathExtension, pendingTranscription: pending ? true : nil)
        second = imported?.1 ?? Entry(title: "Second", transcript: "2", notes: "private-2", fileExtension: AVAudioRecorder.source.pathExtension)
        self.capture = mode == "capture" || mode == "manualCapture"
        self.bytes = bytes
        let control = Replies()
        self.control = control
        if let imported { identifiers = [imported.0.id, imported.1.id] }
        else if !capture {
            _ = try Entry.load()
            for entry in [first, second] {
                try entry.save()
                try bytes.write(to: entry.audio)
                identifiers.append(entry.id)
            }
        }
        book = Journal(recognize: { url, _ in try await control.recognize(url) })
    }

    private func wait(_ predicate: @MainActor () async -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(8)
        while !(await predicate()) {
            precondition(ContinuousClock.now < end, "worker or recorder timeout")
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    private func writes(_ enabled: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: enabled ? 0o700 : 0o500],
                                              ofItemAtPath: Entry.folder.path)
    }

    private func number(_ id: UUID?) -> Int {
        guard let id else { return 0 }
        guard let position = identifiers.firstIndex(of: id) else {
            preconditionFailure("Unexpected note outside the set of requested recordings")
        }
        return position + 1
    }

    private func observeWorker() async throws {
        if let task = book.observedJob, !tokens.contains(book.observedAttempt) {
            tokens.append(book.observedAttempt)
            activeTasks.append(task)
            let count = tokens.count
            try await wait { await self.control.starts.count == count }
        }
    }

    private func measureJobs() async throws -> [Any] {
        let current = book.entries
        let persisted = try Entry.load()
        func body(_ text: String) -> Int { text.isEmpty ? 4 : Int(text)! }
        func snapshot(_ entries: [Entry]) -> [Int] {
            let left = entries.first { $0.id == first.id }
            let right = entries.first { $0.id == second.id }!
            return [left.map { body($0.transcript) } ?? 0, Int(right.transcript)!,
                    left.map { Int($0.notes.split(separator: "-").last!)! } ?? 0]
        }
        let sent = await control.starts.map { url in
            number(UUID(uuidString: url.deletingPathExtension().lastPathComponent))
        }
        let pending = await control.outstanding
        let token = book.recognizing == nil ? 0 : tokens.firstIndex(of: book.observedAttempt)! + 1
        precondition(book.queue.count <= 1 && book.unsaved.isSubset(of: [first.id]))
        precondition(token == 0 || number(book.recognizing) == sent[token - 1])
        var shared = [Int]()
        for id in identifiers {
            if let entry = current.first(where: { $0.id == id }) {
                // The default share may include neither a private memo nor an audio attachment.
                shared.append(body(entry.exportText()))
                precondition(entry.rendered(.txt) == (entry.transcript.isEmpty ? nil : entry.transcript))
                if entry.transcript != first.transcript { precondition(entry.speakers == nil) }
                precondition(tryBytes(entry.audio) == bytes)
                if let disk = persisted.first(where: { $0.id == id }) {
                    precondition(disk.title == entry.title)
                    if id == first.id && first.bookmarked == true {
                        precondition(disk.marks == [2] && entry.marks == [2] && disk.bookmarked == true)
                    }
                }
            } else {
                shared.append(0)
            }
        }
        func needs(_ entries: [Entry]) -> Bool {
            precondition(entries.first { $0.id == second.id }?.pendingTranscription == nil)
            return entries.first { $0.id == first.id }?.pendingTranscription == true
        }
        return [mode == "auto" ? "auto" : "jobs", snapshot(current), snapshot(persisted), !book.unsaved.isEmpty,
                sent, pending, token, number(book.queue.first), book.failures.keys.map { number($0) }.sorted(),
                shared, needs(current), needs(persisted)]
    }

    private func tryBytes(_ file: URL) -> Data? { try? Data(contentsOf: file) }

    private func measureCapture() throws -> [Any] {
        let saved = try Entry.load()
        let index = saved.map { number($0.id) }.sorted()
        let notes = book.entries.map { number($0.id) }.sorted()
        let jobs = identifiers.filter { book.isProcessing($0) }.map { number($0) }
        let path = number(book.path.first)
        let mic = book.recording?.isRecording == true ? number(book.draft.id) : 0
        let raw = firstRecorder.flatMap { tryBytes($0.url) } ?? Data()
        let media = raw.isEmpty ? 0 : (raw == bytes ? 2 : 1)
        let phase: String
        if AVAudioApplication.permission != nil {
            phase = book.observedRequest ? (identifiers.isEmpty ? "permission" : "restart")
                                         : (identifiers.isEmpty ? "withdrawn" : "withdrawn2")
        } else if book.preparing { phase = "wait" }
        else if book.recording != nil { phase = book.paused ? "paused" : (mic == 1 ? "live" : "second") }
        else if let notice = book.message {
            if notice.contains("No audio") { phase = "empty" }
            else if notice.contains("clean up") { phase = "cleanup" }
            else if notice.contains("stopped early") {
                precondition(notice.hasSuffix("To start a new note, tap Record in your notebook."))
                phase = "saved"
            }
            else if notice.contains("kept") { phase = "warning" }
            else { preconditionFailure("Unexpected recording notice") }
        } else if path != 0 { phase = path == 1 ? "edit" : "done" }
        else { phase = identifiers.isEmpty ? "home" : "back" }
        if notes.contains(1), media == 2 {
            guard let player = book.loadPlayer(for: identifiers[0]) else { preconditionFailure("unplayable") }
            precondition(abs(player.duration - 20) < 0.1 && !player.isPlaying)
        }
        if let original = firstRecorder, notes.contains(1) {
            precondition(!original.isRecording && original.stops == 1)
        }
        let automatic = saved.first { $0.id == identifiers.first }?.pendingTranscription == true
        return ["capture", phase, mic, media, index, notes, path, jobs, automatic]
    }

    private func command(_ key: String, _ x: Int) async throws {
        switch key {
        case "record":
            AVAudioApplication.delay = true
            AVAudioRecorder.outcome = .empty
            permitting = Task { await book.start() }
            try await wait { AVAudioApplication.permission != nil }
        case "permission":
            if x == 2 { try writes(false) }
            let permission = AVAudioApplication.permission!
            AVAudioApplication.permission = nil
            permission.resume(returning: x != 0)
            await permitting!.value
            permitting = nil
            AVAudioApplication.delay = false
            if x == 2 { try writes(true) }
            if let recording = book.recording {
                identifiers.append(book.draft.id)
                if identifiers.count == 1 {
                    firstRecorder = recording
                    firstDelegate = recording.delegate
                }
            } else if book.message != nil { book.dismissMessage() }
        case "interruptStart", "repeat": book.stop(interrupted: true)
        case "blocked": await book.start()
        case "toggle": book.pauseOrResume()
        case "call":
            if x == 1 { try bytes.prefix(128).write(to: firstRecorder!.url) }
            AVAudioRecorder.outcome = x == 2 ? .playable : (mode == "manualCapture" ? .unavailable : .empty)
            book.stop(interrupted: true)
        case "late":
            try bytes.write(to: firstRecorder!.url)
        case "deadline": try await wait { !self.book.preparing }
        case "cleanupError":
            try writes(false)
            try await wait { !self.book.preparing }
            try writes(true)
        case "deleteEmpty":
            book.delete(book.entries.first!)
        case "manual":
            let id = book.path.first!
            if mode == "manualCapture" { precondition(book.loadPlayer(for: id) == nil) }
            book.enqueue(id)
        case "finish", "oldDelegate":
            firstDelegate!.audioRecorderDidFinishRecording(firstRecorder!, successfully: true)
            try await Task.sleep(for: .milliseconds(10))
        case "ok": book.dismissMessage()
        case "back": book.path = []
        case "stop2":
            AVAudioRecorder.outcome = .playable
            book.stop()
        case "submit": book.enqueue(identifiers[x - 1])
        case "cancel", "cancelBlocked":
            if key == "cancelBlocked" { try writes(false) }
            book.cancel(identifiers[x - 1])
            if key == "cancelBlocked" { try writes(true) }
        case "edit", "note", "retry", "delete":
            if x == 0 { try writes(false) }
            if key == "retry" { book.retryEdits() }
            else if key == "delete" { book.delete(first) }
            else {
                let current = book.entries.first { $0.id == first.id }!
                if key == "edit" { book.edit(first.id, field: \.transcript, to: current.transcript == "3" ? "1" : "3") }
                else { book.edit(first.id, field: \.notes, to: current.notes == "private-1" ? "private-2" : "private-1") }
            }
            if x == 0 { try writes(true) }
        case "success", "invalid", "writeError", "noSpeech", "noSpeechBlocked", "invalidBlocked":
            let blocked = key == "writeError" || key.hasSuffix("Blocked")
            if blocked { try writes(false) }
            if key.hasPrefix("noSpeech") { await control.reject(x) }
            else { await control.finish(x, valid: !key.hasPrefix("invalid")) }
            await activeTasks[x - 1].value
            if blocked { try writes(true) }
        default: preconditionFailure(key)
        }
    }

    func record(_ commands: [String]) async throws -> [[Any]] {
        var rows = [[Any]]()
        for word in ["init"] + commands {
            let digit = word.last?.wholeNumberValue
            let key = digit == nil || word == "stop2" ? word : String(word.dropLast())
            let x = key == word ? 0 : digit!
            if key != "init" { try await command(key, x) }
            try await observeWorker()
            let values = capture ? try measureCapture() : try await measureJobs()
            rows.append([[key, x]] + values)
        }
        for id in identifiers { book.cancel(id) }
        for index in await control.outstanding { await control.finish(index, valid: false) }
        for active in activeTasks { await active.value }
        return rows
    }
}

@main private struct Recorder {
    @MainActor static func main() async throws {
        let files = FileManager.default
        let folder = Entry.folder
        precondition(CommandLine.arguments.contains("-DuoDemo"))
        precondition(folder.deletingLastPathComponent().standardizedFileURL.path == URL.temporaryDirectory.standardizedFileURL.path)
        precondition(UUID(uuidString: folder.lastPathComponent) != nil)
        let bytes = try Data(contentsOf: AVAudioRecorder.source)
        let cases = try JSONDecoder().decode([[String]].self, from: FileHandle.standardInput.readToEnd()!)
        var result = [[[Any]]]()
        for example in cases {
            if example[0] == "recovery" {
                result.append(try await RecoveryTrace.run(example[1], bytes))
            } else if example[0] == "results" {
                result.append(try await ResultTrace.run(example, bytes))
            } else if example[0] == "batch" {
                let probe = try BatchTrace(example, audio: bytes)
                result.append(try await probe.run())
            } else {
                let basic = ["jobs", "auto", "capture", "manualCapture"].contains(example[0])
                let imported = basic ? nil : try await Run.recovered(example[0])
                let task = try Run(mode: example[0], bytes: bytes, imported: imported)
                result.append(try await task.record(Array(example.dropFirst())))
            }
            try files.removeItem(at: folder)
        }
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: result))
    }
}
