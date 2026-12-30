// Run Tests/check.sh from ios. These cases never ask for microphone access.
import AVFoundation
import Foundation

@main struct JournalFaults {
    @MainActor static func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !condition() {
            precondition(ContinuousClock.now < deadline, "Timed out waiting for a recorder transition")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @MainActor static func main() async throws {
        let manager = FileManager.default
        let root = Entry.folder
        precondition(CommandLine.arguments.contains("-DuoDemo"))
        precondition(root.path.hasPrefix(URL.temporaryDirectory.path))
        let book = Journal(automatic: false)
        defer { try? manager.removeItem(at: root) }
        let source = AVAudioRecorder.source
        let sourceBytes = try Data(contentsOf: source)
        let unknown = root.appending(path: UUID().uuidString + ".wav")
        let broken = Entry()
        try sourceBytes.write(to: unknown)
        try sourceBytes.write(to: broken.audio)
        try Data("{".utf8).write(to: broken.metadata)
        func snapshot() throws -> [String: Data] {
            let items = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            return try Dictionary(uniqueKeysWithValues: items.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
        }
        let before = try snapshot()
        func checkClean() throws {
            let after = try snapshot()
            precondition(before == after && book.entries.isEmpty && book.path.isEmpty && book.recording == nil)
        }

        // Read-only directory forces a real atomic file write failure.
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        await book.start()
        precondition(AVAudioRecorder.attempts == 0 && book.message?.contains("save") == true)
        await book.importAudio(source)
        precondition(book.message?.contains("save") == true)
        book.trySample()
        precondition(book.message?.contains("save") == true)
        try checkClean()
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        print("Metadata write failure prevented capture, import and sample creation")

        await book.start()
        try checkClean()
        AVAudioRecorder.outcome = .empty
        await book.start()
        precondition(book.recording != nil && Journal().entries == [book.draft])
        book.stop()
        book.stop()
        try await wait { !book.preparing }
        precondition(book.message?.contains("No audio") == true)
        try checkClean()
        await book.importAudio(broken.metadata)
        try checkClean()
        await book.importAudio(root.appending(path: "missing.wav"))
        try checkClean()
        print("Failed recorder, empty file, repeated stop and invalid imports left no files")

        AVAudioRecorder.outcome = .unavailable
        await book.start()
        book.stop()
        let unverified = try Data(contentsOf: book.draft.audio)
        precondition(unverified == Data("unreadable".utf8) && Journal().entries == [book.draft])
        book.delete(book.draft)
        try checkClean()
        print("Unverifiable nonempty recording remained indexed and deletable")

        AVAudioRecorder.outcome = .playable
        await book.start()
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        book.stop()
        let recovered = Journal()
        precondition(recovered.entries == [book.draft] && book.entries == recovered.entries)
        let savedBytes = try Data(contentsOf: book.draft.audio)
        precondition(savedBytes == sourceBytes)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        book.delete(book.draft)
        try checkClean()
        print("Recording survived loss of directory write access before stop and reloaded")

        AVAudioRecorder.outcome = .empty
        await book.start()
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        book.stop()
        try await wait { !book.preparing }
        precondition(book.entries == [book.draft] && Journal().entries == book.entries)
        let emptyBytes = try Data(contentsOf: book.draft.audio)
        precondition(emptyBytes.isEmpty && book.message?.contains("clean up") == true)
        precondition(!book.isProcessing(book.draft.id) && book.recording == nil)
        book.dismissMessage()
        precondition(book.path.isEmpty && book.loadPlayer(for: book.draft.id) == nil)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        book.delete(book.draft)
        try checkClean()
        print("Failed rollback kept the unfinished note deletable")

        AVAudioApplication.delay = true
        let pending = Task { await book.start() }
        try await wait { AVAudioApplication.permission != nil }
        let attempts = AVAudioRecorder.attempts
        book.stop(interrupted: true)
        AVAudioApplication.permission?.resume(returning: true)
        await pending.value
        AVAudioApplication.delay = false
        precondition(AVAudioRecorder.attempts == attempts && !book.preparing)
        try checkClean()
        print("Cancelled permission response never started capture")

        func begin(_ outcome: AVAudioRecorder.Outcome) async -> AVAudioRecorder {
            book.message = nil
            AVAudioRecorder.outcome = outcome
            await book.start()
            guard let device = book.recording, device.delegate != nil else { fatalError("No recorder") }
            return device
        }
        func verify(_ device: AVAudioRecorder, bytes: Data) throws {
            precondition(book.recording == nil && !book.preparing && device.stops == 1 && device.delegate == nil)
            precondition(book.entries == [book.draft] && Journal().entries == book.entries)
            if book.message != nil {
                precondition(book.path.isEmpty)
                book.dismissMessage()
                book.dismissMessage()
                precondition(book.message == nil)
            }
            precondition(book.path == [book.draft.id] && device.url == book.draft.audio)
            let saved = try Data(contentsOf: device.url)
            precondition(saved == bytes)
            book.delete(book.draft)
            try checkClean()
        }

        let original = await begin(.playable)
        let old = original.delegate!
        // Encoder can report an error on a background thread while still recording.
        let beforeError = AVAudioSession.deactivations
        await Task.detached {
            old.audioRecorderEncodeErrorDidOccur(original, error: CocoaError(.fileWriteOutOfSpace))
            old.audioRecorderDidFinishRecording(original, successfully: false)
        }.value
        try await wait { book.recording == nil }
        book.stop()
        precondition(book.message?.contains("stopped early") == true)
        precondition(AVAudioSession.deactivations == beforeError + 1)
        try verify(original, bytes: sourceBytes)
        print("Off-actor encoding error, failed finish and Stop recovered exactly one playable note")

        for success in [false, true] {
            let device = await begin(.empty)
            try sourceBytes.write(to: device.url)
            device.isRecording = false
            let delegate = device.delegate!
            await Task.detached {
                delegate.audioRecorderDidFinishRecording(device, successfully: success)
            }.value
            try await wait { book.recording == nil }
            precondition(book.message?.contains("stopped early") == true)
            try verify(device, bytes: sourceBytes)
        }
        print("Both unexpected finish flags preserved existing audio and stopped the timer")

        let late = await begin(.empty)
        let delayed = late.delegate!
        delayed.audioRecorderEncodeErrorDidOccur(late, error: nil)
        try await wait { book.recording == nil }
        precondition(book.preparing && late.stops == 1 && Journal().entries == [book.draft])
        book.stop(interrupted: true)
        await book.start()
        try sourceBytes.write(to: late.url)
        delayed.audioRecorderDidFinishRecording(late, successfully: true)
        try await wait { !book.preparing }
        precondition(book.message?.contains("stopped early") == true)
        try verify(late, bytes: sourceBytes)
        print("Late final bytes after an encoding failure survived repeated interruption and restart attempts")

        let firstTake = await begin(.playable)
        var firstEntry = book.draft
        precondition(firstEntry.recordingSession == RecordingFile.session && firstEntry.fileExtension == "wav")
        precondition(firstEntry.reservationTitle == firstEntry.title)
        firstEntry.recordingSession = nil
        firstEntry.reservationTitle = nil
        let reference = try AVAudioFile(forReading: source)
        firstEntry.duration = Double(reference.length) / reference.processingFormat.sampleRate
        let firstDelegate = firstTake.delegate!
        let started = AVAudioRecorder.attempts
        book.stop(interrupted: true)
        book.stop(interrupted: true)
        precondition(book.message?.contains("stopped early") == true)
        precondition(book.message?.hasSuffix("To start a new note, tap Record in your notebook.") == true)
        precondition(book.path.isEmpty && book.recording == nil && !book.preparing)
        book.dismissMessage()
        precondition(book.path == [firstEntry.id])
        await book.start() // still in the editor
        book.path = []
        try await Task.sleep(for: .milliseconds(1100))
        precondition(book.recording == nil && !firstTake.isRecording && AVAudioRecorder.attempts == started)
        precondition(firstTake.stops == 1 && Journal().entries == [firstEntry])
        let nextTake = await begin(.playable)
        firstDelegate.audioRecorderDidFinishRecording(firstTake, successfully: false)
        try await Task.sleep(for: .milliseconds(50))
        precondition(book.recording === nextTake && nextTake.isRecording && nextTake.url != firstTake.url)
        book.stop()
        precondition(book.message == nil && Journal().entries == [book.draft, firstEntry])
        let audio = try AVAudioFile(forReading: firstEntry.audio)
        let duration = Double(audio.length) / audio.processingFormat.sampleRate
        let reread = try Data(contentsOf: firstEntry.audio)
        precondition(reread == sourceBytes && duration > 0)
        print("Interrupted clip reopens at \(duration)s. No restart after dismissal. Manual restart saved a distinct clip, original identical.")
        book.delete(book.draft)
        book.delete(firstEntry)
        try checkClean()

        let flushing = await begin(.empty)
        let finishing = flushing.delegate!
        book.stop(interrupted: true)
        finishing.audioRecorderDidFinishRecording(flushing, successfully: false)
        try await Task.sleep(for: .milliseconds(100))
        precondition(book.preparing, "A finish callback discarded the reservation before final bytes arrived")
        try sourceBytes.write(to: flushing.url)
        try await wait { !book.preparing }
        try verify(flushing, bytes: sourceBytes)
        print("Finish callback before delayed bytes did not remove the reservation")

        // The first 128 bytes of the AAC fixture contain no playable frames.
        if source.pathExtension == "m4a" {
            for late in [false, true] {
                let recorder = await begin(.empty)
                let delegate = recorder.delegate!
                let id = book.draft.id
                let starts = AVAudioRecorder.attempts
                try sourceBytes.prefix(128).write(to: recorder.url)
                book.stop(interrupted: true)
                delegate.audioRecorderDidFinishRecording(recorder, successfully: true)
                try await Task.sleep(for: .milliseconds(250))
                precondition(book.preparing && book.recording == nil && book.path.isEmpty)
                await book.start()
                precondition(AVAudioRecorder.attempts == starts)
                if !late { try sourceBytes.write(to: recorder.url) }
                try await wait { !book.preparing }
                precondition(book.message?.contains(late ? "kept" : "stopped early") == true)
                book.dismissMessage()
                precondition(book.path == [id])
                if late {
                    precondition(book.loadPlayer(for: id) == nil)
                    book.edit(id, field: \.notes, to: "Keep these notes")
                    try sourceBytes.write(to: recorder.url)
                    precondition(Journal().entries.first?.notes == "Keep these notes")
                }
                guard let player = book.loadPlayer(for: id) else { fatalError("Final audio unavailable") }
                precondition(abs(player.duration - 20) < 0.1 && !player.isPlaying)
                let saved = try Data(contentsOf: recorder.url)
                precondition(saved == sourceBytes && book.path == [id])
                precondition(book.recording == nil && recorder.stops == 1 && AVAudioRecorder.attempts == starts)
                book.delete(book.draft)
                precondition(book.loadPlayer(for: id) == nil)
                try checkClean()
                print("Incomplete AAC + early finish recovered \(player.duration)s \(late ? "by retry in open editor" : "within deadline"). No playback or recording started.")
            }
        }

        let silent = await begin(.empty)
        let current = silent.delegate!
        old.audioRecorderEncodeErrorDidOccur(original, error: nil)
        delayed.audioRecorderDidFinishRecording(late, successfully: false)
        current.audioRecorderDidFinishRecording(original, successfully: false)
        // Keep the new take live through a full monitor interval and the old cleanup deadline.
        try await Task.sleep(for: .milliseconds(1200))
        precondition(book.recording === silent && silent.stops == 0 && book.message == nil)
        try sourceBytes.write(to: silent.url)
        silent.isRecording = false
        try await wait { book.recording == nil }
        precondition(book.message?.contains("stopped early") == true)
        try verify(silent, bytes: sourceBytes)
        print("Stale and mismatched delegates ignored, silent recorder exit recovered automatically")

        let rapid = await begin(.playable)
        await book.start()
        let queued = rapid.delegate!
        queued.audioRecorderDidFinishRecording(rapid, successfully: true)
        book.stop()
        book.stop(interrupted: true)
        await Task.yield()
        precondition(book.message == nil)
        try verify(rapid, bytes: sourceBytes)
        print("Rapid double start, manual stop and interruption with queued callback saved only once")

        if source.pathExtension == "wav" {
            let prefix = await begin(.empty)
            let callback = prefix.delegate!
            try sourceBytes.prefix(sourceBytes.count / 2).write(to: prefix.url)
            let available = try AVAudioFile(forReading: prefix.url).length
            precondition(available > 0 && available < reference.length)
            book.stop(interrupted: true)
            callback.audioRecorderDidFinishRecording(prefix, successfully: true)
            try await Task.sleep(for: .milliseconds(15))
            precondition(book.preparing && book.entries.isEmpty && book.draft.duration == nil)
            try sourceBytes.write(to: prefix.url)
            callback.audioRecorderDidFinishRecording(prefix, successfully: true)
            try await wait { !book.preparing }
            let count = AVAudioRecorder.attempts
            await book.start()
            precondition(AVAudioRecorder.attempts == count && book.recording == nil)
            precondition(book.entries.count == 1 && book.draft.duration == firstEntry.duration)
            try verify(prefix, bytes: sourceBytes)
            print("Playable partial PCM waited for the complete take without starting a second recorder")
        }

        let interrupted = await begin(.unavailable)
        book.stop(interrupted: true)
        book.stop()
        try await wait { !book.preparing }
        precondition(book.message?.contains("kept") == true)
        precondition(book.message?.contains("tap Record") == false)
        try verify(interrupted, bytes: Data("unreadable".utf8))
        print("Interruption preserved unreadable partial bytes with a playback warning")

        // A readable but unfinished header can claim zero frames with data after it.
        let header = root.appending(path: UUID().uuidString + ".wav")
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
        let writer = try AVAudioFile(forWriting: header, settings: format.settings)
        writer.close()
        var bytes = try Data(contentsOf: header)
        try manager.removeItem(at: header)
        bytes.append(sourceBytes.suffix(4096))
        let unfinished = await begin(.empty)
        try bytes.write(to: unfinished.url)
        let frames = try AVAudioFile(forReading: unfinished.url).length
        precondition(frames == 0)
        unfinished.delegate?.audioRecorderEncodeErrorDidOccur(unfinished, error: nil)
        try await wait { book.recording == nil && !book.preparing }
        precondition(book.message?.contains("kept") == true)
        try verify(unfinished, bytes: bytes)
        print("Nonempty output with a zero-frame header was kept byte for byte")

        let empty = await begin(.empty)
        empty.delegate?.audioRecorderEncodeErrorDidOccur(empty, error: nil)
        try await wait { book.recording == nil && !book.preparing }
        precondition(empty.stops == 1 && book.message?.contains("No audio") == true)
        try checkClean()
        print("Zero-byte encoder failure without a finish callback left no phantom note")

        let missing = await begin(.empty)
        try manager.removeItem(at: missing.url)
        book.stop()
        missing.delegate?.audioRecorderDidFinishRecording(missing, successfully: false)
        try await wait { !book.preparing }
        precondition(book.message?.contains("No audio") == true)
        try checkClean()
        print("Missing output reported as empty and removed only its reservation")

        await book.importAudio(source)
        let imported = book.entries[0]
        let copy = try Data(contentsOf: imported.audio)
        precondition(copy == sourceBytes && Journal().entries == [imported])
        // Reload before another run loop or view update. A newly entered
        // character must not depend on the editor staying on screen.
        var updated = imported
        updated.title = "Garden supplies"
        book.edit(imported.id, field: \.title, to: updated.title)
        updated.transcript = "North meadow pickup"
        book.edit(imported.id, field: \.transcript, to: updated.transcript)
        for c in "Marigold trays in shed 🌱\nOrder seeds" {
            updated.notes.append(c)
            book.edit(imported.id, field: \.notes, to: updated.notes)
            precondition(Journal().entries == [updated])
        }
        precondition(book.unsaved.isEmpty)
        print("Title, transcript, notes and each new character persisted before redraw")

        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        book.message = nil
        book.edit(imported.id, field: \.notes, to: "Check soil")
        precondition(book.message?.contains("save") == true && book.unsaved == [imported.id])
        book.message = nil
        book.edit(imported.id, field: \.notes, to: "Check soil again")
        book.retryEdits()
        precondition(book.message == nil && Journal().entries == [updated])
        updated.notes = "Check soil again"
        precondition(book.entries == [updated])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        book.retryEdits()
        precondition(book.unsaved.isEmpty && Journal().entries == [updated])
        let retainedAudio = try Data(contentsOf: imported.audio)
        precondition(retainedAudio == sourceBytes)
        print("Retry after a real file write failure saved the latest text and preserved audio")

        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        book.edit(imported.id, field: \.title, to: "Pending change")
        precondition(book.unsaved == [imported.id])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        try manager.removeItem(at: imported.audio)
        book.delete(imported)
        book.edit(imported.id, field: \.notes, to: "Late callback")
        book.retryEdits()
        precondition(book.unsaved.isEmpty && Journal().entries.isEmpty)
        try checkClean()
        let untouched = try Data(contentsOf: source)
        precondition(untouched == sourceBytes)
        print("Import, missing companion deletion and preservation of originals and legacy files passed")
    }
}
