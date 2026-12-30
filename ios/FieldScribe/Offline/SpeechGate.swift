// Adapted for iPhone from Beebo 1.1. File input only. See NOTICE.txt.
import Foundation

/// Frame input independently of the size of a Core Audio callback or a file read.
struct SpeechGate {
    struct Frame {
        let samples: [Float]
        let voice: Bool
    }

    private var stream: SileroVAD.Stream
    private var pending = [Float]()
    private var previousGain: Double?
    private let boostQuietSpeech: Bool
    private var recentPeak: Float = 0

    init(model: SileroVAD, boostQuietSpeech: Bool = false) {
        self.boostQuietSpeech = boostQuietSpeech
        stream = model.makeStream()
        pending.reserveCapacity(SileroVAD.frameSize)
    }

    mutating func push(_ input: inout ArraySlice<Float>) throws -> Frame? {
        let count = min(SileroVAD.frameSize - pending.count, input.count)
        pending.append(contentsOf: input.prefix(count))
        input = input.dropFirst(count)
        return pending.count == SileroVAD.frameSize ? try finish() : nil
    }

    mutating func finish() throws -> Frame? {
        guard !pending.isEmpty else { return nil }
        let raw = pending
        pending.removeAll(keepingCapacity: true)
        var probe = raw
        probe.append(contentsOf: repeatElement(0, count: SileroVAD.frameSize - raw.count))
        applyGain(to: &probe)
        let probability = try stream.probability(probe)
        // Only the detector gets a padded or level-adjusted copy.
        return Frame(samples: raw, voice: probability >= 0.5)
    }

    // Adapted from nVAD src/gain.rs, Copyright 2026 Grigori Kochanov,
    // Apache-2.0. Initializing from the first audible frame instead of a
    // lookahead keeps capture causal. Apply the gain only to the VAD probe.
    private mutating func applyGain(to probe: inout [Float]) {
        if boostQuietSpeech {
            // A faint recording can sit below the gain controller's RMS floor.
            // Lift only the detector copy toward a −40 dB peak, by at most 32×.
            // Respond immediately to louder speech and let peaks decay over
            // roughly 300 ms so brief gaps do not boost background noise.
            let peak = probe.reduce(Float.zero) { max($0, abs($1)) }
            recentPeak = max(peak, recentPeak * 0.9)
            if recentPeak > 0 && recentPeak < 0.01 {
                let boost = min(32, 0.01 / recentPeak)
                for i in probe.indices { probe[i] *= boost }
            }
        }
        let mean = probe.reduce(0.0) { $0 + Double($1) } / Double(probe.count)
        let power = probe.reduce(0.0) { sum, sample in
            let value = Double(sample) - mean
            return sum + value * value
        }
        let rms = sqrt(power / Double(probe.count))
        let floorDB = -70.0
        let limitDB = 30.0
        guard rms >= pow(10.0, floorDB / 20.0) else { return }
        // A moderate target keeps quiet speech detectable without boosting
        // as many short non-speech sounds as the original −23 dB reference.
        let target = pow(10.0, -32.0 / 20.0)
        let desired = min(limitDB * log(10.0) / 20.0, max(0.0, log(target / rms)))
        let start = previousGain ?? desired
        let smoothing = exp(-32.0 / (desired < start ? 100.0 : 500.0))
        let current = smoothing * start + (1 - smoothing) * desired
        previousGain = current
        let gain = Float(exp(current))
        for i in probe.indices { probe[i] *= gain }
    }
}
