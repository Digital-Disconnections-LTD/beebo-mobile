import Foundation
import AVFoundation

private actor ControlledSpeech {
    private var replies = [Int: CheckedContinuation<OfflineTranscript, Error>]()
    private(set) var starts = 0

    func run(_ audio: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> OfflineTranscript {
        starts += 1
        let token = starts
        progress(0.51)
        progress(0.04) // An out-of-order worker must never rewind the indicator.
        return try await withCheckedThrowingContinuation { replies[token] = $0 }
    }

    func noSpeech(_ index: Int) {
        guard let reply = replies.removeValue(forKey: index) else { preconditionFailure("No such job") }
        reply.resume(throwing: OfflineSpeech.Failure.noSpeech)
    }

    func finish(_ index: Int, _ word: String) {
        guard let reply = replies.removeValue(forKey: index) else { preconditionFailure("No such job") }
        reply.resume(returning: OfflineTranscript(cues: [.init(start: 0, end: 1, text: word)]))
    }
}

@main struct PhoneChecks {
    @MainActor static func until(_ check: @MainActor () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(35)
        while !(await check()) {
            precondition(ContinuousClock.now < deadline, "Timed out")
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // A pending first attempt has different write semantics from a manual replacement.
    @MainActor private static func finishPending(_ bytes: Data, cancel: Bool) async throws {
        let files = FileManager.default
        let root = Entry.folder
        var a = Entry(title: "A", notes: "old memo", fileExtension: "wav")
        a.pendingTranscription = true
        let b = Entry(title: "B", transcript: "original", notes: "separate memo", fileExtension: "wav")
        for entry in [a, b] {
            try bytes.write(to: entry.audio)
            try entry.save()
        }
        let speech = ControlledSpeech()
        let book = Journal(recognize: { try await speech.run($0, progress: $1) })
        try await until { await speech.starts == 1 }
        precondition(book.recognizing == a.id)
        book.enqueue(b.id)
        precondition(book.queue == [b.id])
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        book.edit(a.id, field: \.notes, to: "latest memo")
        let old = try Entry.load().first { $0.id == a.id }
        precondition(book.unsaved == [a.id] && old == a)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        if cancel {
            book.cancel(a.id)
            await speech.finish(1, "Too late")
        } else {
            await speech.noSpeech(1)
        }
        try await until { await speech.starts == 2 }
        let saved = try Entry.load().first { $0.id == a.id }!
        precondition(saved.pendingTranscription == nil && saved.notes == "latest memo" && saved.transcript.isEmpty)
        precondition(book.unsaved.isEmpty && (book.failures[a.id] == nil) == cancel && book.recognizing == b.id)
        await speech.finish(2, "B finished")
        try await until { book.recognizing == nil }
        let reopened = try Entry.load()
        let second = reopened.first { $0.id == b.id }!
        precondition(second.notes == b.notes && second.transcript == "B finished")
        for entry in [a, b] {
            let retained = try Data(contentsOf: entry.audio)
            precondition(retained == bytes)
            book.delete(entry)
        }
        precondition(book.entries.isEmpty)
        print("An automatic attempt ended by \(cancel ? "cancel" : "failure") saved the latest memo and advanced the queue")
    }

    @MainActor private static func manualUnfinished() async throws {
        let speech = ControlledSpeech()
        let book = Journal(recognize: { try await speech.run($0, progress: $1) })
        AVAudioRecorder.outcome = .unavailable
        await book.start()
        book.stop(interrupted: true)
        try await until { !book.preparing }
        let take = book.entries.first!
        precondition(book.recording == nil && book.loadPlayer(for: take.id) == nil)
        precondition(book.message?.contains("kept") == true && !book.isProcessing(take.id))
        book.dismissMessage()
        precondition(book.path == [take.id])
        book.enqueue(take.id)
        try await until { await speech.starts == 1 }
        precondition(book.recognizing == take.id && book.loadPlayer(for: take.id) == nil)
        await speech.noSpeech(1)
        try await until { book.recognizing == nil }
        let retained = try Data(contentsOf: take.audio)
        precondition(book.failures[take.id] != nil && retained == Data("unreadable".utf8))
        book.delete(take)
        precondition(book.entries.isEmpty)
        print("An unfinished take skipped automatic work and accepted a manual request before playback")
    }

    @MainActor static func main() async throws {
        precondition(CommandLine.arguments.contains("-DuoDemo"))
        let root = Entry.folder
        let files = FileManager.default
        let garden = URL(fileURLWithPath: CommandLine.arguments.last!)
        let bytes = try Data(contentsOf: garden)
        precondition(root.path.hasPrefix(URL.temporaryDirectory.path))
        defer { try? files.removeItem(at: root) }

        let book = Journal()
        if CommandLine.arguments.contains("-WithoutModel") {
            // This executable runs in a second, empty bundle directory. Both real
            // recognition paths must fail locally when their dependencies are absent.
            await book.importAudio(garden)
            try await until { book.recognizing == nil }
            let entry = book.entries.first!
            precondition(book.failures[entry.id] == OfflineSpeech.Failure.unavailable.localizedDescription)
            let saved = try Entry.load().first!
            let retained = try Data(contentsOf: saved.audio)
            precondition(saved.pendingTranscription == nil && saved.transcript.isEmpty && retained == bytes)
            do {
                _ = try await OfflineSpeech.transcribeQuietly(saved.audio, progress: { _ in })
                preconditionFailure("Unexpected recognition without bundled resources")
            } catch OfflineSpeech.Failure.unavailable {}
            print("Missing bundled model left the imported clip intact and both recognition paths unavailable")
            return
        }
        try await finishPending(bytes, cancel: false)
        try await finishPending(bytes, cancel: true)
        try await manualUnfinished()
        let legacy = Entry(title: "Old garden", transcript: "Before 1.2", notes: "PRIVATE", fileExtension: "wav")
        let oldObject: [String: Any] = [
            "id": legacy.id.uuidString, "created": legacy.created.timeIntervalSinceReferenceDate,
            "title": legacy.title, "transcript": legacy.transcript, "notes": legacy.notes,
            "fileExtension": legacy.fileExtension
        ]
        try JSONSerialization.data(withJSONObject: oldObject).write(to: legacy.metadata)
        try bytes.write(to: legacy.audio)
        let before = try Entry.load()
        precondition(before.count == 1 && before[0].notes == "PRIVATE" && before[0].cues == nil)
        precondition(before[0].exportText() == "Before 1.2" && before[0].rendered(.srt) == nil)
        precondition(before[0].rendered(.txt, includingNotes: true) == "Before 1.2\n\nPRIVATE")
        precondition(!Entry.validExtension("json") && !Entry.validExtension("../wav"))
        precondition(!Entry.validExtension("JSON") && !Entry.validExtension(""))
        print("Legacy compatibility and transcript-only defaults passed")

        book.trySample()
        precondition(book.entries.count == 1 && book.recognizing == book.entries[0].id)
        let sample = book.entries[0]
        try await until { book.recognizing == nil }
        let done = book.entries[0]
        print("Bundled recognition", done.transcript, book.failures.values)
        precondition(done.transcript.lowercased().contains("garden") && done.transcript.lowercased().contains("friday"))
        precondition(done.cues?.count ?? 0 > 0 && done.duration ?? 0 > 5)
        precondition(book.path == [sample.id] && book.failures.isEmpty)
        book.edit(done.id, field: \.notes, to: "PRIVATE")
        book.bookmark(done.id)
        book.mark(done.id, at: 1.5)
        book.mark(done.id, at: 0.5)
        book.mark(done.id, at: 1.5)
        precondition(book.entries[0].marks == [0.5])
        let active = Journal().entries.first(where: { $0.id == done.id })!
        let copy = try Data(contentsOf: active.audio)
        precondition(active.bookmarked == true && active.notes == "PRIVATE" && copy == bytes)
        for format in TranscriptFormat.allCases {
            let rendered = active.rendered(format)!
            precondition(!rendered.contains("PRIVATE") && rendered.lowercased().contains("garden"))
            if format.needsTiming {
                precondition(rendered.contains(" --> "))
                precondition(active.rendered(format, includingNotes: true) == rendered)
            }
        }
        precondition(active.rendered(.vtt)!.hasPrefix("WEBVTT\n"))
        print("Sample → model → title, private notes, marker and favorite → cold open → TXT, MD, SRT and VTT passed")

        let standard = ControlledSpeech()
        let boosted = ControlledSpeech()
        let retries = Journal(quietRecognition: { try await boosted.run($0, progress: $1) },
                              recognize: { try await standard.run($0, progress: $1) })
        let first = retries.entries[0], next = retries.entries[1]
        retries.tryQuietSpeech(first.id)
        precondition(retries.recognizing == nil)
        retries.enqueue(first.id)
        retries.enqueue(next.id)
        try await until { await standard.starts == 1 }
        await standard.noSpeech(1)
        try await until { await standard.starts == 2 }
        precondition(retries.canTryQuietSpeech(first.id) && !retries.canTryQuietSpeech(next.id))
        retries.tryQuietSpeech(first.id)
        retries.tryQuietSpeech(first.id)
        precondition(retries.queue == [first.id])
        retries.cancel(first.id)
        precondition(retries.queue.isEmpty && retries.canTryQuietSpeech(first.id))
        retries.enqueue(first.id)
        await standard.noSpeech(2)
        try await until { await standard.starts == 3 }
        await standard.noSpeech(3)
        try await until { retries.recognizing == nil }
        retries.tryQuietSpeech(first.id)
        retries.enqueue(next.id)
        try await until { await boosted.starts == 1 }
        retries.cancel(first.id)
        try await until { await standard.starts == 4 }
        await boosted.finish(1, "discarded quiet pass")
        await standard.noSpeech(4)
        try await until { retries.recognizing == nil }
        precondition(retries.entries[0] == first && retries.entries[1] == next)
        retries.tryQuietSpeech(first.id)
        try await until { await boosted.starts == 2 }
        retries.edit(first.id, field: \.notes, to: "Private update during retry")
        await boosted.finish(2, "Recovered whisper")
        try await until { retries.recognizing == nil }
        precondition(!retries.canTryQuietSpeech(first.id) && retries.canTryQuietSpeech(next.id))
        precondition(retries.entries[0].transcript == "Recovered whisper")
        precondition(retries.entries[0].notes == "Private update during retry")
        retries.edit(next.id, field: \.transcript, to: "Entered manually")
        precondition(!retries.canTryQuietSpeech(next.id))
        print("Quiet retry requires a blank, remains local to one request, survives cancellation and protects edits")

        let local = ControlledSpeech()
        let jobs = Journal(recognize: { try await local.run($0, progress: $1) })
        let a = jobs.entries[0]
        let b = jobs.entries[1]
        jobs.enqueue(a.id)
        jobs.enqueue(a.id)
        jobs.enqueue(b.id)
        try await until { jobs.progress == 0.51 }
        precondition(jobs.queue == [b.id] && jobs.recognizing == a.id)
        jobs.edit(a.id, field: \.transcript, to: "Owner edited this")
        precondition(jobs.recognizing == b.id && jobs.queue.isEmpty)
        try await until { await local.starts == 2 }
        await local.finish(1, "late result")
        jobs.edit(b.id, field: \.notes, to: "Changed during decode")
        await local.finish(2, "Second file")
        try await until { jobs.recognizing == nil }
        precondition(jobs.entries[0].transcript == "Owner edited this" && !jobs.entries[0].hasTiming)
        precondition(jobs.entries[1].transcript == "Second file" && jobs.entries[1].notes == "Changed during decode")
        jobs.enqueue(a.id)
        try await until { await local.starts == 3 }
        jobs.cancel(a.id)
        jobs.enqueue(a.id)
        try await until { await local.starts == 4 }
        await local.finish(3, "old job")
        await local.finish(4, "current job")
        try await until { jobs.recognizing == nil }
        precondition(jobs.entries[0].transcript == "current job")
        jobs.enqueue(a.id)
        try await until { await local.starts == 5 }
        jobs.delete(a)
        await local.finish(5, "cannot resurface")
        try await Task.sleep(for: .milliseconds(90))
        precondition(!files.fileExists(atPath: a.audio.path) && !files.fileExists(atPath: a.metadata.path))
        print("Queue, duplicate submit, stale completion, edit, cancel/retry and delete during decode passed")

        var timed = Entry(title: "Timings")
        try timed.accept(.init(cues: [
            .init(start: 0, end: 3, text: "Ship it Friday, no I mean Thursday."),
            .init(start: 3, end: 4.2, text: "um call Sam")
        ]))
        let original = timed.transcript
        precondition(timed.toggleClean())
        print("Clean", timed.transcript)
        precondition(!timed.transcript.contains("Friday") && timed.transcript.contains("Thursday"))
        precondition(timed.toggleClean() && timed.transcript == original)
        precondition(timed.toggleClean())
        precondition(timed.editCue(start: 3, text: "Phone Sammy."))
        try timed.save()
        var reopened = Journal().entries.first(where: { $0.id == timed.id })!
        precondition(reopened.toggleClean() && reopened.transcript.contains("Friday"))
        precondition(reopened.transcript.contains("Phone Sammy.") && reopened.rendered(.srt)!.contains("00:00:03,000"))
        do {
            try timed.accept(.init(cues: [.init(start: .infinity, end: -1, text: "bad")]))
            preconditionFailure("Bad interval accepted")
        } catch {}
        print("Reversible correction, timed user edits, timestamps after reopen and malformed intervals passed")

        let batch = Journal()
        let bad = root.appendingPathComponent("broken.wav")
        try Data("broken".utf8).write(to: bad)
        let count = batch.entries.count
        await batch.importFiles([garden, bad, garden])
        precondition(batch.failedImports == ["broken.wav"] && batch.entries.count == count + 2)
        try await until { batch.recognizing == nil }
        precondition(batch.queue.isEmpty && batch.entries.prefix(2).allSatisfy { $0.hasTiming })
        precondition(batch.entries[0].audio != batch.entries[1].audio)
        let intact = try Data(contentsOf: garden)
        precondition(intact == bytes)
        print("Good, broken, good import → two distinct searchable recordings, original unchanged")

        AVAudioRecorder.outcome = .playable
        let take = Journal()
        await take.start()
        let device = take.recording!
        precondition(device.isMeteringEnabled)
        device.currentTime = 2
        take.markRecording()
        take.pauseOrResume()
        try await Task.sleep(for: .milliseconds(1100))
        precondition(take.paused && !device.isRecording && take.recording === device)
        take.pauseOrResume()
        precondition(!take.paused && device.isRecording)
        take.pauseOrResume()
        let attempts = AVAudioRecorder.attempts
        take.stop(interrupted: true)
        try await until { !take.preparing && take.recognizing == nil }
        precondition(take.recording == nil && device.stops == 1 && take.entries[0].marks == [2])
        precondition(take.entries[0].hasTiming && take.path.isEmpty)
        take.dismissMessage()
        let actual = try Data(contentsOf: take.entries[0].audio)
        precondition(take.path == [take.entries[0].id] && actual == bytes && AVAudioRecorder.attempts == attempts)
        print("Recording double → mark → pause through watchdog → resume → interruption → transcribed with mic off")
    }
}
