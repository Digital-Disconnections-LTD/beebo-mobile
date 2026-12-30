// Host checks use local fixtures only. No microphone, playback or permission prompts.
import AVFoundation
import Foundation
import Synchronization

@main
struct Checks {
    static func main() async throws {
        let arguments = CommandLine.arguments
        let sample = URL(fileURLWithPath: arguments[1])
        let folder = URL(fileURLWithPath: arguments[2], isDirectory: true)
        let action = arguments[3]
        if action == "missing" {
            do {
                _ = try await OfflineSpeech.transcribe(sample) { _ in preconditionFailure() }
                preconditionFailure("Accepted a missing model")
            } catch OfflineSpeech.Failure.unavailable {
                print("PASS missing or damaged model")
            }
            return
        }

        let garden = try read(sample)
        let wav = folder.appendingPathComponent("fixture.wav")
        if action == "long" {
            let repeats = Int(arguments[4])!
            let seconds = repeats * 10
            let period = garden + [Float](repeating: 0, count: 160_000 - garden.count)
            try write(period, to: wav, repeats: repeats)
            let start = ContinuousClock.now
            let words = try await recognize(wav, duration: Double(seconds))
            precondition(words.cues.count == repeats)
            for (index, cue) in words.cues.enumerated() {
                precondition(cue.text.lowercased().contains("garden"))
                precondition(cue.start >= Double(10 * index) - 0.25 && cue.end <= Double(10 * index + 7))
            }
            print("PASS", seconds, "seconds,", words.cues.count, "cues in", start.duration(to: .now))
            return
        }

        let original = try await recognize(sample, duration: Double(garden.count) / 16_000)
        precondition(original.text.localizedCaseInsensitiveContains("Garden"))
        precondition(original.text.localizedCaseInsensitiveContains("Sam tomorrow morning"))
        print("PASS Garden sample")
        try write(garden.map { $0 / 32 }, to: wav)
        let quiet = try await recognize(wav, duration: Double(garden.count) / 16_000)
        precondition(quiet.text.localizedCaseInsensitiveContains("garden"))
        print("PASS quiet speech")

        // At this level Garden is below the default detection floor. Verify
        // that a manual retry changes only its own job, even across a cancel.
        try write(garden.map { $0 / 8_192 }, to: wav)
        let faintData = try Data(contentsOf: wav)
        try await expectNoSpeech(wav)
        try await cancel(wav, at: 0.2, quiet: true)
        let faint = try await recognize(wav, duration: Double(garden.count) / 16_000, quiet: true)
        precondition(faint.text.localizedCaseInsensitiveContains("garden"))
        precondition(faint.text.localizedCaseInsensitiveContains("Sam tomorrow morning"))
        let unchanged = try Data(contentsOf: wav)
        precondition(unchanged == faintData)
        try await expectNoSpeech(wav)
        print("PASS explicit quieter retry, cancellation, unchanged source and default detector")

        let silence = [Float](repeating: 0, count: 80_000)
        try write(silence, to: wav)
        try await expectNoSpeech(wav)
        try await expectNoSpeech(wav, quiet: true)
        try write([Float.nan] + silence, to: wav)
        await reject(wav)
        for data in [Data(), Data("not audio".utf8)] {
            try data.write(to: wav)
            await reject(wav)
        }
        await reject(URL(string: "data:audio/wav;base64,AA==")!)
        await reject(folder)
        await reject(folder.appendingPathComponent("missing.wav"))
        print("PASS silence and invalid inputs")

        for (rate, channels) in [(8_000, 1), (16_000, 2), (44_100, 2), (48_000, 2)] {
            let frames = rate * 12 + rate / 10
            try write((0..<frames).map { Float(sin(2 * Double.pi * 440 * Double($0) / Double(rate))) },
                      to: wav, rate: rate, channels: channels)
            let file = try AudioFileReader(url: wav)
            var count = 0
            while let block = try file.read() {
                precondition((1...8_000).contains(block.count))
                precondition(block.contains { abs($0) > 0.1 })
                count += block.count
            }
            precondition(count == 193_600)
        }
        print("PASS mono, stereo, resampling and exact end of file")

        try checkMix(wav)
        try writeChannels([garden, garden.map { -$0 }], to: wav)
        try await cancel(wav, at: 0.2)
        let recovered = try await recognize(wav, duration: Double(garden.count) / 16_000)
        precondition(recovered.cues == original.cues)
        try writeChannels([silence, [Float.nan] + silence.dropFirst()], to: wav)
        await reject(wav)
        print("PASS channel polarity, cancellation, retry and invalid second channel")

        let fixture = garden + [Float](repeating: 0, count: 160_000 - garden.count)
        try write(fixture, to: wav, repeats: 6)
        for point in [-1.0, 0, 0.2, 0.99, 1] {
            try await cancel(point == 0.2 ? wav : sample, at: point)
        }
        let after = try await recognize(sample, duration: Double(garden.count) / 16_000)
        precondition(after.cues == original.cues)
        print("PASS cancellation before start, after preparation, during import, at EOF and on completion, then retry")

        do {
            _ = try await OfflineSpeech.transcribe(wav) { value in
                if value == 0.2 {
                    let handle = try! FileHandle(forWritingTo: wav)
                    try! handle.truncate(atOffset: 128)
                    try! handle.close()
                }
            }
            preconditionFailure("Truncated file returned a partial transcript")
        } catch {
            precondition(!(error is OfflineSpeech.Failure) && !error.localizedDescription.isEmpty)
        }
        print("PASS no partial result after a read failure")

        if let path = ProcessInfo.processInfo.environment["BEEBO_AAC"] {
            let recovered = try await recognize(URL(fileURLWithPath: path), duration: 20.05)
            precondition(recovered.cues.count >= 3 && (recovered.cues.last?.end ?? 0) >= 19)
            precondition(recovered.text.localizedCaseInsensitiveContains("garden"))
            print("PASS Garden20 AAC through the final second")
        }

        if arguments.count > 4 {
            let fixtures = URL(fileURLWithPath: arguments[4], isDirectory: true)
            let english = try read(fixtures.appendingPathComponent("en.wav"))
            let meeting = try read(fixtures.appendingPathComponent("meeting.wav"))
            let gap = [Float](repeating: 0, count: 16_000)
            let left = garden + gap + [Float](repeating: 0, count: english.count)
            let right = [Float](repeating: 0, count: garden.count) + gap + english
            try writeChannels([left, right], to: wav)
            let turns = try await recognize(wav, duration: Double(left.count) / 16_000)
            precondition(turns.cues.first?.text.lowercased().contains("garden") == true)
            precondition(turns.cues.last?.text.lowercased().contains("address") == true)
            print("PASS separate speech on left and right channels")
            var thirty = [Float](repeating: 0, count: 30 * 16_000)
            for (start, clip) in [(0, garden), (12 * 16_000, english), (thirty.count - meeting.count, meeting)] {
                thirty.replaceSubrange(start..<(start + clip.count), with: clip)
            }
            try write(thirty, to: wav)
            let sequence = try await recognize(wav, duration: 30)
            let markers = ["garden", "address", "prototype", "build next"]
            precondition(sequence.cues.count == markers.count)
            for (marker, cue) in zip(markers, sequence.cues) {
                precondition(cue.text.localizedCaseInsensitiveContains(marker))
            }
            precondition(sequence.cues[1].start > 11 && sequence.cues.last?.end == 30)
            print("PASS 30 seconds, all four distinct phrases including speech across a window and at EOF")
        }
    }

    static func expectNoSpeech(_ url: URL, quiet: Bool = false) async throws {
        let transcribe = quiet ? OfflineSpeech.transcribeQuietly : OfflineSpeech.transcribe
        do {
            _ = try await transcribe(url) { value in precondition(value < 1) }
            preconditionFailure("Unexpected transcript")
        } catch OfflineSpeech.Failure.noSpeech {}
    }

    static func cancel(_ url: URL, at point: Double, quiet: Bool = false) async throws {
        let transcribe = quiet ? OfflineSpeech.transcribeQuietly : OfflineSpeech.transcribe
        let fired = Mutex(false)
        let task = Task {
            if point < 0 { withUnsafeCurrentTask { $0?.cancel() } }
            return try await transcribe(url) { value in
                precondition(!fired.withLock { $0 })
                if value >= point {
                    fired.withLock { $0 = true }
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
        }
        do {
            _ = try await task.value
            preconditionFailure("Cancelled job returned text")
        } catch is CancellationError {
            precondition(fired.withLock { $0 } == (point >= 0))
        }
    }

    static func reject(_ url: URL) async {
        do {
            _ = try await OfflineSpeech.transcribe(url) { value in precondition(value < 1) }
            preconditionFailure("Accepted invalid recording")
        } catch {
            precondition(!(error is OfflineSpeech.Failure) && !error.localizedDescription.isEmpty)
        }
    }

    static func recognize(_ url: URL, duration: Double, quiet: Bool = false) async throws -> OfflineTranscript {
        let transcribe = quiet ? OfflineSpeech.transcribeQuietly : OfflineSpeech.transcribe
        let updates = Mutex<[Double]>([])
        let result = try await transcribe(url) { value in
            updates.withLock { $0.append(value) }
        }
        let values = updates.withLock { $0 }
        precondition(values.first == 0 && values.last == 1 && values.count <= 101)
        precondition(zip(values, values.dropFirst()).allSatisfy(<))
        precondition(!result.text.isEmpty && result.text == result.cues.map(\.text).joined(separator: " "))
        var end = 0.0
        for cue in result.cues {
            precondition(cue.id == cue.start && cue.start >= end && cue.end > cue.start && cue.end <= duration)
            end = cue.end
        }
        let copied = try JSONDecoder().decode([SpeechCue].self, from: JSONEncoder().encode(result.cues))
        precondition(copied == result.cues)
        return result
    }

    static func read(_ url: URL) throws -> [Float] {
        let file = try AudioFileReader(url: url)
        var samples = [Float]()
        while let chunk = try file.read() {
            samples += chunk
            precondition(samples.count <= 16_000 * 15, "Expected a short test sample")
        }
        return samples
    }

    // Different simultaneous tones require preserving both channels. Include
    // polarity changes, independent speakers and a short final read.
    static func checkMix(_ url: URL) throws {
        for rate in [16_000, 44_100, 48_000] {
            let frames = rate + rate / 10
            let tone = (0..<frames).map { Float(sin(2 * Double.pi * 440 * Double($0) / Double(rate))) / 4 }
            let other = (0..<frames).map { Float(sin(2 * Double.pi * 900 * Double($0) / Double(rate))) / 4 }
            let zero = [Float](repeating: 0, count: frames)
            try writeChannels([tone], to: url, rate: rate)
            let a = try read(url)
            try writeChannels([other], to: url, rate: rate)
            let b = try read(url)
            precondition(a.count == 17_600 && b.count == a.count)
            precondition(a.contains { $0 > 0.2 } && b.contains { $0 > 0.2 })
            let opposite = tone.map { -$0 }
            let near = zip(tone, other).map { -0.9 * $0 + 0.1 * $1 }
            let changing = tone.indices.map { $0 < rate / 2 ? tone[$0] : opposite[$0] }
            let cases: [([[Float]], [Float])] = [
                ([tone, tone], a), ([tone, opposite], a), ([tone, changing], a),
                ([tone, zero], a), ([zero, tone], a), ([zero, tone, opposite, zero], a),
                ([tone, other], zip(a, b).map { ($0 + $1) / 2 }),
                ([tone, near], zip(a, b).map { 0.95 * $0 - 0.05 * $1 })
            ]
            for (channels, expected) in cases {
                try writeChannels(channels, to: url, rate: rate)
                let actual = try read(url)
                precondition(actual.count == expected.count)
                let error = zip(actual, expected).reduce(0.0) { total, pair in
                    let delta = Double(pair.0 - pair.1)
                    return total + delta * delta
                }
                precondition(sqrt(error / Double(actual.count)) < 0.001)
            }
        }
    }

    static func write(_ samples: [Float], to url: URL, repeats: Int = 1, rate: Int = 16_000, channels: Int = 1) throws {
        let tracks = (0..<channels).map { channel in
            samples.indices.map { $0 * channels / samples.count == channel ? samples[$0] : 0 }
        }
        try writeChannels(tracks, to: url, repeats: repeats, rate: rate)
    }

    static func writeChannels(_ channels: [[Float]], to url: URL, repeats: Int = 1, rate: Int = 16_000) throws {
        let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels.count))!
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channelLayout: layout)
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: url, settings: settings)
        defer { file.close() }
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(channels[0].count))!
        buffer.frameLength = buffer.frameCapacity
        for (channel, samples) in channels.enumerated() {
            precondition(samples.count == Int(buffer.frameLength))
            buffer.floatChannelData![channel].update(from: samples, count: samples.count)
        }
        for _ in 0..<repeats { try file.write(from: buffer) }
    }
}
