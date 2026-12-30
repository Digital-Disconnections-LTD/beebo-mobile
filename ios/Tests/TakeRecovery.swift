import AVFoundation
import Foundation

/// Run in separate processes in a private test notebook. Only the microphone is
/// replaced. AVAudioFile, file protection paths, recovery and recognition are real.
@main struct TakeRecovery {
    private static func bytes(_ url: URL) throws -> Data { try Data(contentsOf: url) }

    static func verify(_ ok: Bool, _ description: String) throws {
        if !ok { throw NSError(domain: description, code: 4) }
    }

    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        let fm = FileManager.default
        let folder = Entry.folder
        precondition(args.contains("-DuoDemo") && folder.path.hasPrefix(URL.temporaryDirectory.path))
        precondition(folder.lastPathComponent.hasPrefix("BeeboUITest-"))
        let source = try AVAudioFile(forReading: URL(fileURLWithPath: args.last!))
        let reference = try samples(source)
        let time = Double(source.length) / source.processingFormat.sampleRate

        switch args[1] {
        case "write":
            let journal = Journal()
            AVAudioRecorder.outcome = .empty
            await journal.start()
            let id = journal.draft.id
            guard let device = journal.recording else { fatalError("No reservation") }
            let writer = try AVAudioFile(
                forWriting: device.url, settings: RecordingFile.settings,
                commonFormat: .pcmFormatFloat32, interleaved: false)
            try writer.write(from: reference)
            device.currentTime = 1.25
            journal.markRecording()
            let book = Journal()
            try verify(book.entries.first?.id == id && book.entries.first?.duration == nil, "Active file changed")
            try verify(book.recording == nil && !book.isProcessing(id), "Another reader picked up the microphone")
            try verify(book.entries.first?.recordingSession == RecordingFile.session, "No active reservation")
            withExtendedLifetime((writer, journal)) { _exit(79) }

        case "recover":
            let note = try Entry.load()[0]
            try verify(note.recordingSession != nil && note.recordingSession != RecordingFile.session, "No cold take")
            let torn = try bytes(note.audio)
            // Verify unrelated files, old imports, live writers, malformed chunks,
            // and failed repair retries using the same unfinished audio bytes.
            try controls(torn)
            try emptyAndDamaged()
            let journal = Journal()
            let saved = journal.entries[0]
            try verify(journal.entries.count == 1 && saved.id == note.id, "Repeated recovery created another note")
            try verify(saved.duration == time && saved.marks == [1.25], "Lost time or marker")
            try verify(saved.recordingSession == nil && saved.pendingTranscription == true, "Queue not durable")
            try verify(journal.isProcessing(saved.id) && journal.recording == nil, "Automatic mic restart")
            try verify(AVAudioRecorder.attempts == 0, "Recovery opened a recorder")
            let repaired = try bytes(saved.audio)
            let changed = zip(torn, repaired).filter { $0 != $1 }.count
            try verify(torn.count == repaired.count && changed <= 8, "Unexpected file edits")
            try verify(try !RecordingFile.repairIfNeeded(saved), "Repaired a finished take")
            try compare(saved, reference: reference)
            // Reproduce a second abrupt exit after committing the recovered file
            // but before the queued speech model has had a chance to run.
            withExtendedLifetime(journal) { _exit(79) }

        case "transcribe":
            let journal = Journal()
            let id = journal.entries[0].id
            let deadline = ContinuousClock.now + .seconds(90)
            while journal.isProcessing(id) {
                try verify(ContinuousClock.now < deadline, "Cold recognition stalled")
                try await Task.sleep(for: .milliseconds(20))
            }
            try verify(journal.recording == nil && AVAudioRecorder.attempts == 0, "Mic on after recognition")
            let saved = journal.entries[0]
            try verify(saved.pendingTranscription == nil && saved.transcript.lowercased().contains("garden"),
                       "Missing bundled transcript")
            try verify(saved.hasTiming && saved.marks == [1.25], "Missing cues or marker")
            try compare(saved, reference: reference)
            print("Restored \(source.length) frames, \(time) seconds, \(saved.cues?.count ?? 0) cues, one marker")
            print(saved.transcript)

        case "finish":
            let journal = Journal()
            let entry = journal.entries[0]
            try verify(journal.entries.count == 1 && !journal.isProcessing(entry.id), "Duplicate work on relaunch")
            try verify(AVAudioRecorder.attempts == 0 && entry.transcript.lowercased().contains("garden"),
                       "Recovery did not persist")
            try compare(entry, reference: reference)
            try fm.removeItem(at: folder)
        default: fatalError("Unknown test phase")
        }
    }

    static func samples(_ file: AVAudioFile) throws -> AVAudioPCMBuffer {
        guard let samples = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              samples.format.channelCount == 1 else { throw CocoaError(.fileReadCorruptFile) }
        try file.read(into: samples)
        try verify(samples.frameLength == file.length && file.length > 0, "Unexpected decoded length")
        return samples
    }

    static func compare(_ entry: Entry, reference: AVAudioPCMBuffer) throws {
        let recovered = try samples(AVAudioFile(forReading: entry.audio))
        try verify(recovered.frameLength == reference.frameLength, "Lost samples")
        let n = Int(recovered.frameLength)
        let lhs = UnsafeBufferPointer(start: reference.floatChannelData![0], count: n)
        let rhs = UnsafeBufferPointer(start: recovered.floatChannelData![0], count: n)
        try verify(zip(lhs, rhs).allSatisfy { abs($0 - $1) <= 1 / 32768 }, "Changed capture")
    }

    @MainActor static func emptyAndDamaged() throws {
        let missing = Entry(title: "Voice note · now", fileExtension: "wav", recordingSession: UUID(),
                            reservationTitle: "Voice note · now")
        var renamed = missing
        renamed.id = UUID()
        renamed.title = "Voice note · Site visit"
        try Data().write(to: renamed.audio)
        var old = missing
        old.id = UUID()
        old.reservationTitle = nil
        var zero = missing
        zero.id = UUID()
        var privateText = missing
        privateText.id = UUID()
        privateText.notes = "Typed before ending"
        var invalid = missing
        invalid.id = UUID()
        var named = missing
        named.id = UUID()
        named.title = "Keep me"
        try Data().write(to: zero.audio)
        try Data().write(to: privateText.audio)
        try Data("RIFF".utf8).write(to: invalid.audio)
        for entry in [missing, zero, privateText, invalid, named, renamed, old] { try entry.save() }

        // Temporarily hide the separate, recoverable take. The real cold-start
        // check below must be the first reader to repair it.
        let live = try Entry.load().first { $0.recordingSession != nil && $0.marks == [1.25] }!
        let held = live.metadata.deletingPathExtension().appendingPathExtension("test")
        try FileManager.default.moveItem(at: live.metadata, to: held)
        defer { try? FileManager.default.moveItem(at: held, to: live.metadata) }
        let journal = Journal(automatic: false)
        let expected = Set([privateText.id, invalid.id, named.id, renamed.id, old.id])
        try verify(Set(journal.entries.map(\.id)) == expected, "Empty reservation cleanup changed a real note")
        try verify(journal.message == nil, "A damaged take blocked startup")
        for e in journal.entries { journal.delete(e) }
        try verify(try Entry.load().isEmpty, "A discarded reservation came back")
    }

    static func controls(_ wave: Data) throws {
        var other = Entry(fileExtension: "wav")
        let file = other.audio
        defer { try? FileManager.default.removeItem(at: file) }
        try wave.write(to: file)
        try verify(try !RecordingFile.repairIfNeeded(other), "Edited an import")
        other.recordingSession = RecordingFile.session
        try verify(try !RecordingFile.repairIfNeeded(other), "Edited a live writer")
        other.recordingSession = UUID()
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: file.path)
        var refused = false
        do { _ = try RecordingFile.repairIfNeeded(other) } catch { refused = true }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try verify(try refused && bytes(file) == wave, "Read-only guard failed")
        let header = wave.range(of: Data("data".utf8))!.lowerBound
        for position in [0, 8, 12, 16, header, header + 4] {
            var mutated = wave
            mutated[position] ^= 0xff
            try mutated.write(to: file)
            try verify(try !RecordingFile.repairIfNeeded(other) && bytes(file) == mutated, "Altered invalid header")
        }
        var interrupted = wave
        withUnsafeBytes(of: UInt32(wave.count - 8).littleEndian) { interrupted.replaceSubrange(4..<8, with: $0) }
        try interrupted.write(to: file)
        try verify(try RecordingFile.repairIfNeeded(other), "Second interrupted write not recovered")
        try verify(try !RecordingFile.repairIfNeeded(other), "Non-idempotent repair")
        let finalized = try bytes(file)
        let partial = finalized.prefix(header + 8 + 32_000)
        try partial.write(to: file)
        try verify(try RecordingFile.repairIfNeeded(other), "Final flush loss was not recognized")
        let recovered = try AVAudioFile(forReading: file)
        try verify(recovered.length == 16_000, "Wrong number of surviving complete frames")
        let restored = try bytes(file)
        try verify(partial.suffix(32_000) == restored.suffix(32_000), "Surviving samples changed")
    }
}
