import AVFoundation
import Foundation

@main struct EnvelopeChecks {
    static func main() async throws {
        let src = URL(fileURLWithPath: CommandLine.arguments.last!)
        let envelope = AudioEnvelope.shared
        let garden = try await envelope.read(src)
        precondition(garden.count == 196 && garden.max() == 1)
        precondition(garden.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
        let again = try await envelope.read(src, bars: 196)
        precondition(garden == again)
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
        buffer.frameLength = 48_000
        let channels = buffer.floatChannelData!
        for n in 0..<48_000 {
            channels[0][n] = n == 17_000 ? -1 : 0
            channels[1][n] = n == 47_999 ? 0.25 : 0
        }
        try file.write(from: buffer)
        file.close()
        let waveform = try await envelope.read(url, bars: 4)
        precondition(waveform == [0, 1, 0, 0.5])
        let small = try await envelope.read(url, bars: 0)
        precondition(small == [1])
        let big = try await envelope.read(url, bars: .max)
        precondition(big.count == 512 && big.last == 0.5)
        let canceled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await envelope.read(url)
        }
        do {
            _ = try await canceled.value
            preconditionFailure("Canceled load ran to completion")
        } catch is CancellationError {}
        print("Waveform uses both channels, silence, last frame and bounded storage.")
    }
}
