import AVFoundation
import Accelerate

/// Render the level of the actual recording, including non-speech sounds.
/// This reader never starts a playback session or writes a derived file.
actor AudioEnvelope {
    static let shared = AudioEnvelope()

    func read(_ url: URL, bars requested: Int = 196) throws -> [Float] {
        try Task.checkCancellation()
        let source = try AVAudioFile(forReading: url)
        defer { source.close() }
        let length = source.length
        let format = source.processingFormat
        guard length > 0, format.isStandard, format.channelCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384)
        else { return [] }
        let bars = min(Int(length), min(512, max(1, requested)))
        var peaks = [Float](repeating: 0, count: bars)
        var cursor: AVAudioFramePosition = 0
        while cursor < length {
            try Task.checkCancellation()
            let request = min(AVAudioFramePosition(buffer.frameCapacity), length - cursor)
            try source.read(into: buffer, frameCount: AVAudioFrameCount(request))
            guard let planes = buffer.floatChannelData, buffer.frameLength > 0 else { return [] }
            var offset = 0
            while offset < Int(buffer.frameLength) {
                let bar = min(bars - 1, Int(Double(cursor) * Double(bars) / Double(length)))
                let end = AVAudioFramePosition(ceil(Double(bar + 1) * Double(length) / Double(bars)))
                let count = min(Int(buffer.frameLength) - offset, max(1, Int(end - cursor)))
                for channel in 0..<Int(format.channelCount) {
                    var peak: Float = 0
                    vDSP_maxmgv(planes[channel].advanced(by: offset), 1, &peak, vDSP_Length(count))
                    if peak.isFinite { peaks[bar] = max(peaks[bar], min(peak, 1)) }
                }
                offset += count
                cursor += AVAudioFramePosition(count)
            }
        }
        let ceiling = max(0.0001, peaks.max() ?? 0)
        return peaks.map { sqrt($0 / ceiling) }
    }
}
