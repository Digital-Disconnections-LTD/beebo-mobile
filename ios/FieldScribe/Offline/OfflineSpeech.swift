import Foundation

struct SpeechCue: Codable, Equatable, Sendable, Identifiable {
    let start: Double
    let end: Double
    let text: String
    var id: Double { start }
}

struct OfflineTranscript: Sendable {
    let cues: [SpeechCue]
    var text: String { cues.map(\.text).joined(separator: " ") }
}

enum OfflineSpeech {
    enum Failure: LocalizedError {
        case unavailable, noSpeech, recognition

        var errorDescription: String? {
            switch self {
            case .unavailable: "Beebo couldn’t load its offline speech model. Try reopening the app."
            case .noSpeech: "Beebo couldn’t make out any speech. Try a clearer recording."
            case .recognition: "Beebo couldn’t finish transcribing this recording. Try again."
            }
        }
    }

    private static let worker = Worker()

    /// Progress starts at zero once the model is ready. One means the last phrase is complete.
    static func transcribe(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> OfflineTranscript {
        try await recognize(url, boostQuietSpeech: false, progress: progress)
    }

    /// Explicit retry only. The extra gain can also expose background sounds.
    static func transcribeQuietly(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> OfflineTranscript {
        try await recognize(url, boostQuietSpeech: true, progress: progress)
    }

    private static func recognize(_ url: URL, boostQuietSpeech: Bool,
                                  progress: @escaping @Sendable (Double) -> Void) async throws -> OfflineTranscript {
        try Task.checkCancellation()
        do {
            let result = try await worker.run(url, boostQuietSpeech: boostQuietSpeech, progress: progress)
            try Task.checkCancellation()
            return result
        } catch {
            // A cancellation can race with a read or Core ML error.
            try Task.checkCancellation()
            throw error
        }
    }

    // Serialize whole jobs, including a quick cancel and restart. No audio
    // or Core ML object crosses actors. A failed job never returns partial text.
    private actor Worker {
        func run(_ url: URL, boostQuietSpeech: Bool, progress: @Sendable (Double) -> Void) throws -> OfflineTranscript {
            try Task.checkCancellation()
            return try autoreleasepool {
                let reader = try AudioFileReader(url: url)
                let resources = Bundle.main.resourceURL ?? Bundle.main.bundleURL
                let model: Whistle
                var gate: SpeechGate
                do {
                    let detector = try SileroVAD(modelURL: resources.appendingPathComponent("silero_vad_16k.safetensors"))
                    gate = SpeechGate(model: detector, boostQuietSpeech: boostQuietSpeech)
                    model = try Whistle(directory: resources)
                } catch {
                    try Task.checkCancellation()
                    throw Failure.unavailable
                }
                try Task.checkCancellation()
                progress(0)
                var window = SpeechWindow(model: model)
                var previousPercent = 0
                do {
                    while let block = try autoreleasepool(invoking: reader.read) {
                        var remaining = block[...]
                        while !remaining.isEmpty {
                            try Task.checkCancellation()
                            if let frame = try gate.push(&remaining) { try window.append(frame) }
                        }
                        // Bound UI work even for hours of audio. Reserve the
                        // last percent for the detector tail and final decode.
                        let percent = min(99, Int(100 * Double(reader.framesRead) / Double(reader.length)))
                        if percent > previousPercent {
                            try Task.checkCancellation()
                            progress(Double(percent) / 100)
                            previousPercent = percent
                        }
                    }
                    try Task.checkCancellation()
                    if let tail = try gate.finish() { try window.append(tail) }
                    try window.finish()
                } catch is SileroVAD.Failure {
                    throw Failure.recognition
                }
                try Task.checkCancellation()
                guard !window.cues.isEmpty else { throw Failure.noSpeech }
                progress(1)
                return OfflineTranscript(cues: window.cues)
            }
        }
    }
}

/// Adapted from Beebo 1.1 Recorder.consume. Keep at most one eight-second
/// window and a single detector frame. Cue boundaries use real 16 kHz
/// samples, including discarded silence and excluding detector padding.
private struct SpeechWindow {
    private static let capacity = 128_000
    private let model: Whistle
    private var samples: [Float] = []
    private var offset = 0
    private var voiced = 0
    private var quiet = 0
    private var bestPause = (at: 0, length: 0)
    private(set) var cues: [SpeechCue] = []

    init(model: Whistle) {
        self.model = model
        samples.reserveCapacity(Self.capacity)
    }

    mutating func append(_ frame: SpeechGate.Frame) throws {
        var remaining = frame.samples[...]
        while !remaining.isEmpty {
            let next = remaining.prefix(Self.capacity - samples.count)
            remaining = remaining.dropFirst(next.count)
            samples.append(contentsOf: next)
            if frame.voice {
                voiced += next.count
                quiet = 0
            } else {
                quiet += next.count
            }
            if voiced == 0 {
                // Carry 200 ms before the first voiced frame.
                let discard = max(0, samples.count - 3_200)
                offset += discard
                samples.removeFirst(discard)
                quiet = 0
                continue
            }
            // Prefer a pause of at least 100 ms in the second half. If
            // capacity interrupts speech, retain the audio after that pause.
            if samples.count >= 64_000 && quiet >= 1_600 && quiet > bestPause.length {
                bestPause = (samples.count - quiet / 2, quiet)
            }
            if samples.count == Self.capacity || quiet >= 9_600 {
                let split = quiet < 1_600 && bestPause.at > 0 ? bestPause.at : samples.count
                try render(count: split)
                offset += split
                samples.removeFirst(split)
                quiet = min(quiet, samples.count)
                voiced = samples.count - quiet
                bestPause = (0, 0)
            }
        }
    }

    mutating func finish() throws { try render(count: samples.count) }

    private mutating func render(count: Int) throws {
        guard voiced >= 1_536, count >= 1_600 else { return }
        let text: String
        do {
            text = try autoreleasepool { try model.transcribe(Array(samples.prefix(count))) }
        } catch {
            try Task.checkCancellation()
            throw OfflineSpeech.Failure.recognition
        }
        try Task.checkCancellation()
        if !text.isEmpty {
            cues.append(SpeechCue(start: Double(offset) / 16_000,
                                  end: Double(offset + count) / 16_000, text: text))
        }
    }
}
