// Observe a fresh Journal reading one older voice reservation. Distinct
// process IDs stand in for a reboot. TakeRecovery also tears down a process.
import Foundation
import AVFoundation

@MainActor enum RecoveryTrace {
    static func run(_ kind: String, _ audio: Data) async throws -> [[Any]] {
        let fm = FileManager.default
        let folder = Entry.folder
        _ = try Entry.load()
        var note = Entry(title: "Voice note · recovered", fileExtension: "wav", recordingSession: UUID())
        note.reservationTitle = note.title
        var bytes = audio
        let empty = ["missing", "zero", "zeroBlocked", "written"].contains(kind)
        if empty { bytes = Data() }
        else { note.marks = [1.25, 21] }
        if kind == "written" { note.notes = "typed memo" }
        if kind == "typed" { note.transcript = "typed text" }
        if kind == "mine" { note.recordingSession = RecordingFile.session }
        if kind == "foreign" { note.recordingSession = nil }
        if kind == "badHeader" { bytes = Data("RIFF".utf8) }
        if kind == "torn" {
            precondition(bytes[36..<40].elementsEqual("data".utf8))
            bytes.replaceSubrange(4..<8, with: [0,0,0,0])
            bytes.replaceSubrange(40..<44, with: [0,0,0,0])
        }
        if kind != "missing" { try bytes.write(to: note.audio) }
        try note.save()
        if ["saveBlocked", "zeroBlocked"].contains(kind) {
            try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            precondition(!fm.isWritableFile(atPath: folder.path))
        }
        if kind == "readBlocked" {
            try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: note.audio.path)
            precondition(!fm.isReadableFile(atPath: note.audio.path))
        }
        let attempts = AVAudioRecorder.attempts
        let book = Journal(automatic: kind != "manualOnly", recognize: { _,_ in
            try await Task.sleep(for: .seconds(60))
            throw CancellationError()
        })
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        if kind == "readBlocked" { try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: note.audio.path) }
        let disk = try Entry.load()
        precondition(disk == book.entries && disk.count <= 1)
        let outcome: String
        if let item = disk.first {
            precondition(item.id == note.id && item.notes == note.notes && item.transcript == note.transcript)
            let changed = item.duration != nil
            if changed {
                precondition(item.duration == 20 && item.recordingSession == nil && item.marks == [1.25])
                let restored = try Data(contentsOf: item.audio)
                precondition(restored == audio)
            } else {
                let kept = try Data(contentsOf: item.audio)
                precondition(item == note && kept == bytes)
            }
            outcome = changed ? "saved" : "kept"
        } else {
            precondition(!fm.fileExists(atPath: note.audio.path))
            outcome = "removed"
        }
        let idle = AVAudioRecorder.attempts == attempts && book.recording == nil && !book.preparing
        let queued = book.isProcessing(note.id)
        let pending = disk.first?.pendingTranscription == true
        let notice = book.message == "Recovered a recording in your notebook."
        precondition(book.message == nil || notice)
        precondition(book.path.isEmpty && book.queue.isEmpty)
        let worker = book.observedJob
        book.cancel()
        await worker?.value
        return [[["init",0],"recovery","ready",false,false,true,false],
                [[kind,0],"recovery",outcome,queued,pending,idle,notice]]
    }
}

// Exercise the real multi-file entrypoint, serial callbacks and default
// text selection together. All three WAVs are readable. Replies are synthetic.
@MainActor enum ResultTrace {
    static func run(_ script: [String], _ audio: Data) async throws -> [[Any]] {
        let fm = FileManager.default
        _ = try Entry.load()
        let source = Entry.folder.appending(path: "sources", directoryHint: .isDirectory)
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        let names = ["A","B","C"]
        let inputs = names.map { source.appending(path: $0 + ".wav") }
        for url in inputs { try audio.write(to: url) }
        let control = Replies()
        let book = Journal(recognize: { url,_ in try await control.recognize(url) })
        await book.importFiles(inputs)
        precondition(book.entries.count == 3 && book.interruptedBatch == nil)
        let ids = names.map { title in book.entries.first { $0.title == title }!.id }
        func identity(_ id: UUID) -> Int { ids.firstIndex(of: id)! + 1 }
        var rows = [[Any]]()
        func observe(_ event: String, combined: [Int] = []) throws {
            let disk = try Entry.load()
            precondition(book.entries == disk && book.path.isEmpty && book.recording == nil)
            let byName = ids.map { id in disk.first { $0.id == id }! }
            var texts = [Int]()
            for (i,item) in byName.enumerated() {
                let content = try Data(contentsOf: item.audio)
                precondition(content == audio)
                if item.hasText { precondition(item.transcript == String(i+11) && item.hasTiming) }
                texts.append(item.hasText ? i+11 : 0)
            }
            let waiting = byName.filter { $0.pendingTranscription == true }.map { identity($0.id) }
            let active = book.recognizing.map { [identity($0)] } ?? []
            let failures = book.failures.keys.map(identity).sorted()
            rows.append([[event,0],"results",texts,waiting,active + book.queue.map(identity),failures,combined])
        }
        try observe("init")
        for (offset,command) in script.dropFirst().enumerated() {
            let i = offset+1
            guard i <= 3 else { break }
            let worker = book.observedJob!
            let until = ContinuousClock.now + .seconds(5)
            while await control.outstanding != [i] {
                precondition(ContinuousClock.now < until)
                await Task.yield()
            }
            let starts = await control.starts
            precondition(starts.last == book.entries.first(where: { $0.id == ids[offset] })?.audio)
            if command == "heard" { await control.finish(i, valid: true) }
            else { await control.reject(i) }
            await worker.value
            try observe(command)
        }
        precondition(book.recognizing == nil)
        let next = Journal()
        precondition(next.recognizing == nil && next.entries.count == 3)
        book.edit(ids[0], field: \.notes, to: "private memo")
        var result = TranscriptSelection(book.entries)
        let reverse = script.last == "reverse"
        for id in reverse ? Array(ids.reversed()) : ids { result.toggle(id) }
        let picked = result.order.map(identity)
        let expected = picked.enumerated().map { idx, n in
            "\(idx+1). \(names[n-1])\n\n\(n+10)"
        }.joined(separator: "\n\n\n")
        precondition(result.combined == (picked.count < 2 ? nil : expected))
        try observe(script.last!, combined: picked.count < 2 ? [] : picked)
        return rows
    }
}
