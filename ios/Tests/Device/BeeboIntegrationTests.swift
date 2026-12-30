import AVFoundation
import XCTest
@testable import FieldScribe

/// The host CLI cannot exercise iOS's AAC codec, app resources or file protection.
/// Run with Airplane Mode enabled on an iPhone. No microphone is used here.
@MainActor
final class BeeboIntegrationTests: XCTestCase {
    func testSearchRevealsTheExactParagraph() throws {
        let text = "Garden route\n" + String(repeating: "Meadow path\n", count: 5_900)
            + "Garden   route 2027.\n"
        let search = TranscriptIndex(Entry(notes: text), matching: "Garden route")
        XCTAssertEqual(search.matches.count, 2)
        let field = MatchTextView(frame: CGRect(x: 0, y: 0, width: 270, height: 165), textContainer: nil)
        let last = try XCTUnwrap(search.matches.last?.range)
        field.present(text, selection: last)
        field.layoutIfNeeded()
        XCTAssertEqual(field.text, text)
        XCTAssertNotNil(field.textStorage.attribute(.backgroundColor, at: last.location, effectiveRange: nil))
        XCTAssertEqual(field.accessibilityValue, "Garden   route")
        let caret = try XCTUnwrap(field.position(from: field.beginningOfDocument, offset: last.location))
        XCTAssertTrue(field.bounds.intersects(field.caretRect(for: caret)))
        field.present(text, selection: search.matches.first?.range)
        field.layoutIfNeeded()
        XCTAssertNil(field.textStorage.attribute(.backgroundColor, at: last.location, effectiveRange: nil))
        XCTAssertTrue(field.bounds.intersects(field.caretRect(for: field.beginningOfDocument)))
    }

    private func makeFixture() throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func isolatedBook() throws -> Journal {
        let root = URL.temporaryDirectory.standardizedFileURL
        let parent = Entry.folder.deletingLastPathComponent().standardizedFileURL
        try XCTSkipUnless(root == parent, "The test host did not start with an isolated notebook")
        let book = Journal()
        XCTAssertTrue(book.path.isEmpty)
        return book
    }

    private func waitForRecognition(_ book: Journal) async throws {
        let deadline = ContinuousClock.now + .seconds(100)
        while book.recognizing != nil || !book.queue.isEmpty {
            guard ContinuousClock.now < deadline else {
                XCTFail("Transcription did not drain")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    // Repeat the actual bundled spoken sample at 48 kHz in two channels with
    // a gap between repetitions. This crosses the decoder window twice.
    private func writeAAC(_ url: URL, sample: URL) throws {
        let input = try AVAudioFile(forReading: sample)
        let source = try XCTUnwrap(AVAudioPCMBuffer(
            pcmFormat: input.processingFormat, frameCapacity: AVAudioFrameCount(input.length)
        ))
        try input.read(into: source)
        let channel = try XCTUnwrap(source.floatChannelData?[0])
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000.0,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 128_000
        ])
        defer { file.close() }
        let factor = input.processingFormat.sampleRate / 48_000
        let frames = Int(Double(source.frameLength) / factor)
        let output = try XCTUnwrap(AVAudioPCMBuffer(
            pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames + 48_000)
        ))
        output.frameLength = output.frameCapacity
        let data = try XCTUnwrap(output.floatChannelData)
        for t in 0..<Int(output.frameLength) {
            let value: Float = t < frames ? channel[Int(Double(t) * factor)] : 0
            data[0][t] = value
            data[1][t] = 0.7 * value
        }
        for _ in 0..<3 { try file.write(from: output) }
    }

    func testInterruptedWaveKeepsSpeechTimingAndProtection() async throws {
        _ = try isolatedBook()
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "Garden", withExtension: "wav"))
        let input = try AVAudioFile(forReading: sample)
        let frames = try XCTUnwrap(AVAudioPCMBuffer(
            pcmFormat: input.processingFormat, frameCapacity: AVAudioFrameCount(input.length)))
        try input.read(into: frames)
        let entry = Entry(title: "Interrupted", fileExtension: "wav", marks: [1.25], recordingSession: UUID())
        try entry.save()
        let output = try AVAudioFile(
            forWriting: entry.audio, settings: RecordingFile.settings,
            commonFormat: .pcmFormatFloat32, interleaved: false)
        try output.write(from: frames)
        // Take a snapshot of a real writer before it has finalized the header.
        let live = try Data(contentsOf: entry.audio)
        output.close()
        XCTAssertGreaterThanOrEqual(live.count, Int(input.length) * 2)
        try live.write(to: entry.audio, options: [.atomic, .completeFileProtectionUnlessOpen])
        let recovered = Journal()
        defer { recovered.delete(entry) }
        XCTAssertNil(recovered.recording)
        try await waitForRecognition(recovered)
        let item = try XCTUnwrap(recovered.entries.first { $0.id == entry.id })
        XCTAssertEqual(try AVAudioFile(forReading: item.audio).length, input.length)
        XCTAssertEqual(item.marks, [1.25])
        XCTAssertTrue(item.transcript.localizedCaseInsensitiveContains("garden"))
        XCTAssertTrue(item.hasTiming)
        XCTAssertNil(item.recordingSession)
        XCTAssertNil(item.pendingTranscription)
        XCTAssertNotNil(recovered.loadPlayer(for: entry.id))
        let attrs = try FileManager.default.attributesOfItem(atPath: entry.audio.path)
        XCTAssertEqual(attrs[.protectionKey] as? FileProtectionType, .complete)
        XCTAssertFalse(Journal().isProcessing(entry.id))
    }

    func testQuietRetryWithUnchangedRecording() async throws {
        let book = try isolatedBook()
        let folder = try makeFixture()
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "Garden", withExtension: "wav"))
        let source = try AVAudioFile(forReading: sample)
        let audio = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source.processingFormat,
                                                   frameCapacity: AVAudioFrameCount(source.length)))
        try source.read(into: audio)
        let channels = try XCTUnwrap(audio.floatChannelData)
        for channel in 0..<Int(source.processingFormat.channelCount) {
            for frame in 0..<Int(audio.frameLength) { channels[channel][frame] /= 8192 }
        }
        let input = folder.appending(path: "Quiet.wav")
        let writer = try AVAudioFile(forWriting: input, settings: source.processingFormat.settings)
        try writer.write(from: audio)
        writer.close()
        let original = try Data(contentsOf: input)
        await book.importFiles([input])
        try await waitForRecognition(book)
        let note = try XCTUnwrap(book.entries.first)
        XCTAssertTrue(book.canTryQuietSpeech(note.id))
        XCTAssertTrue(note.transcript.isEmpty)
        book.tryQuietSpeech(note.id)
        try await waitForRecognition(book)
        XCTAssertTrue(book.entries.first?.transcript.localizedCaseInsensitiveContains("garden") == true)
        XCTAssertFalse(book.canTryQuietSpeech(note.id))
        XCTAssertEqual(try Data(contentsOf: note.audio), original)
        XCTAssertEqual(try Data(contentsOf: input), original)
        book.delete(note)
    }

    func testFirstUseAACBatchThroughSubtitlesRelaunchAndDeletion() async throws {
        let book = try isolatedBook()
        let folder = try makeFixture()
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "Garden", withExtension: "wav"))
        XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription"))
        let aac = folder.appending(path: "Monday.m4a")
        let unreadable = folder.appending(path: "Tuesday.m4a")
        let wav = folder.appending(path: "Wednesday.wav")
        try writeAAC(aac, sample: sample)
        try Data([0x3F]).write(to: unreadable)
        try FileManager.default.copyItem(at: sample, to: wav)
        let original = try Data(contentsOf: aac)
        let ids = Set(book.entries.map(\.id))
        await book.importFiles([aac, unreadable, wav])
        let added = book.entries.filter { !ids.contains($0.id) }
        defer {
            for item in added where book.entries.contains(where: { $0.id == item.id }) { book.delete(item) }
        }
        XCTAssertEqual(added.count, 2)
        XCTAssertEqual(book.failedImports, ["Tuesday.m4a"])
        XCTAssertTrue(book.path.isEmpty)
        try await waitForRecognition(book)
        XCTAssertTrue(book.failures.isEmpty)
        let monday = try XCTUnwrap(book.entries.first { !ids.contains($0.id) && $0.title == "Monday" })
        let wednesday = try XCTUnwrap(book.entries.first { !ids.contains($0.id) && $0.title == "Wednesday" })
        XCTAssertTrue(wednesday.transcript.localizedCaseInsensitiveContains("garden"))
        XCTAssertTrue(monday.transcript.localizedCaseInsensitiveContains("garden"))
        XCTAssertTrue(monday.hasTiming)
        let seconds = try XCTUnwrap(monday.duration)
        XCTAssertGreaterThan(seconds, 15)
        let player = try XCTUnwrap(book.loadPlayer(for: monday.id))
        XCTAssertEqual(player.duration, seconds, accuracy: 0.25)
        XCTAssertFalse(player.isPlaying)
        let lines = try XCTUnwrap(monday.cues)
        XCTAssertGreaterThanOrEqual(lines.count, 3)
        XCTAssertGreaterThan(try XCTUnwrap(lines.last).end, seconds - 5)
        for (first, second) in zip(lines, lines.dropFirst()) {
            XCTAssertLessThanOrEqual(first.end, second.start)
        }
        book.mark(monday.id, at: 4.5)
        book.bookmark(monday.id)
        book.edit(monday.id, field: \.notes, to: "PRIVATE NOTE")
        book.editCue(monday.id, start: try XCTUnwrap(lines.first).start, text: "Garden plan.")
        let restored = try XCTUnwrap(Journal().entries.first { $0.id == monday.id })
        XCTAssertEqual(restored.marks, [4.5])
        XCTAssertEqual(restored.bookmarked, true)
        XCTAssertEqual(restored.notes, "PRIVATE NOTE")
        for format in TranscriptFormat.allCases {
            let rendered = try XCTUnwrap(restored.rendered(format))
            XCTAssertTrue(rendered.contains("Garden plan."))
            XCTAssertFalse(rendered.contains("PRIVATE NOTE"))
            let included = try XCTUnwrap(restored.rendered(format, includingNotes: true))
            XCTAssertEqual(included.contains("PRIVATE NOTE"), !format.needsTiming)
            if format.needsTiming { XCTAssertTrue(rendered.contains(" --> ")) }
        }
        let resources = try Entry.folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(resources.isExcludedFromBackup, true)
        #if !targetEnvironment(simulator)
        for url in [restored.audio, restored.metadata] {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual(attributes[.protectionKey] as? FileProtectionType, .complete)
        }
        #endif
        XCTAssertEqual(try Data(contentsOf: restored.audio), original)
        book.delete(restored)
        XCTAssertFalse(Journal().entries.contains { $0.id == monday.id })
        XCTAssertFalse(FileManager.default.fileExists(atPath: monday.audio.path))
        XCTAssertEqual(try Data(contentsOf: aac), original)
    }

    func testCancelAndEditDuringFirstRecognition() async throws {
        let book = try isolatedBook()
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "Garden", withExtension: "wav"))
        await book.importAudio(sample)
        let id = try XCTUnwrap(book.path.first)
        let entry = try XCTUnwrap(book.entries.first { $0.id == id })
        defer { book.delete(entry) }
        book.cancel(id)
        book.enqueue(id)
        book.edit(id, field: \.transcript, to: "My own words")
        try await Task.sleep(for: .milliseconds(400))
        let edited = try XCTUnwrap(Journal().entries.first { $0.id == id })
        XCTAssertEqual(edited.transcript, "My own words")
        XCTAssertFalse(book.isProcessing(id))
        XCTAssertNil(edited.rendered(.srt))
        XCTAssertNotNil(book.loadPlayer(for: id))
    }
}
