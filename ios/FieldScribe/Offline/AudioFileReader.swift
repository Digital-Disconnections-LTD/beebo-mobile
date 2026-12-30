// Adapted from Beebo 1.1. Journal already copied the audio into the app’s folder.
import AVFoundation
import Foundation

private struct FileError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// Confined to the recognition worker. Reads at most half a second per pull.
final class AudioFileReader {
    private let file: AVAudioFile
    let length: AVAudioFramePosition
    private(set) var framesRead: AVAudioFramePosition = 0
    private let conversion: (AVAudioConverter, AVAudioPCMBuffer)?
    private let output: AVAudioPCMBuffer
    private var producedAudio = false

    init(url: URL) throws {
        guard url.isFileURL else { throw FileError("Choose a local audio file.") }
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let source = try? AVAudioFile(forReading: url)
        else { throw FileError("Cannot open this recording. Choose a readable, supported audio file.") }
        file = source
        length = source.length
        guard length > 0 else { throw FileError("This recording is empty.") }
        let format = source.processingFormat
        let unsupported = FileError("Cannot convert this recording to 16 kHz mono audio.")
        // Keep the original channel layout through resampling. Summing
        // channels in the converter can cancel an inverted microphone.
        var target = format.streamDescription.pointee
        target.mSampleRate = 16_000
        // Limit the two PCM buffers to about 2 MiB even for surround files.
        guard format.isStandard, format.sampleRate.isFinite, format.sampleRate > 0,
              (1...32).contains(format.channelCount),
              let resampled = AVAudioFormat(streamDescription: &target, channelLayout: format.channelLayout)
        else { throw unsupported }
        let direct = format.sampleRate == target.mSampleRate
        guard let output = AVAudioPCMBuffer(pcmFormat: direct ? format : resampled, frameCapacity: 8_000)
        else { throw unsupported }
        self.output = output
        if direct {
            conversion = nil
        } else {
            guard let converter = AVAudioConverter(from: format, to: resampled),
                  let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_192)
            else { throw unsupported }
            conversion = (converter, input)
        }
    }

    deinit { file.close() }

    // Querying framePosition before a codec is available can raise an Objective-C
    // exception. Count successful sequential reads and let read(into:) report errors.
    private func fill(_ buffer: AVAudioPCMBuffer, requested: AVAudioFrameCount) throws -> Bool {
        try Task.checkCancellation()
        let remaining = length - framesRead
        guard remaining > 0 else { return false }
        let count = min(requested, buffer.frameCapacity, AVAudioFrameCount(clamping: remaining))
        let damaged = FileError("Could not read the recording. The file may be damaged.")
        do {
            try file.read(into: buffer, frameCount: count)
        } catch let error as NSError where error.code == kAudioConverterErr_FormatNotSupported {
            throw FileError("This audio format could not be decoded. Try a PCM WAV file.")
        } catch {
            throw damaged
        }
        guard buffer.frameLength > 0 else { throw damaged }
        framesRead += AVAudioFramePosition(buffer.frameLength)
        return true
    }

    private func convert(_ converter: AVAudioConverter, input: AVAudioPCMBuffer) throws -> Bool {
        var conversionError: NSError?
        var readError: Error?
        let status = converter.convert(to: output, error: &conversionError) { [self] requested, state in
            // Signal EOF to drain the converter's trailing frames, including short final buffers.
            state.pointee = .endOfStream
            do {
                guard readError == nil, try fill(input, requested: requested) else { return nil }
            } catch {
                readError = error
                return nil
            }
            state.pointee = .haveData
            return input
        }
        try Task.checkCancellation()
        if let readError { throw readError }
        guard status != .error, conversionError == nil else { throw FileError("Audio conversion failed.") }
        return status != .endOfStream || output.frameLength > 0
    }

    func read() throws -> [Float]? {
        output.frameLength = 0
        let hasAudio: Bool
        if let (converter, input) = conversion {
            hasAudio = try convert(converter, input: input)
        } else {
            hasAudio = try fill(output, requested: output.frameCapacity)
        }
        if !hasAudio, producedAudio { return nil }
        guard output.frameLength > 0, let channels = output.floatChannelData
        else { throw FileError("Could not decode audio from this recording.") }
        var mono = Array(UnsafeBufferPointer(start: channels[0], count: Int(output.frameLength)))
        if output.format.channelCount > 1 {
            try mix(channels, into: &mono)
        }
        guard mono.allSatisfy(\.isFinite) else { throw FileError("The recording contains invalid audio samples.") }
        producedAudio = true
        return mono
    }

    // Work in 50 ms slices so polarity can change inside a file. Add both
    // sides of a conversation, reversing a channel only for strong negative
    // correlation. Skip digital silence so a single live microphone keeps
    // its original level.
    private func mix(_ channels: UnsafePointer<UnsafeMutablePointer<Float>>, into mono: inout [Float]) throws {
        let count = Int(output.format.channelCount)
        for start in stride(from: 0, to: mono.count, by: 800) {
            try Task.checkCancellation()
            let range = start..<min(start + 800, mono.count)
            var active = mono[range].contains { $0 != 0 } ? 1 : 0
            for channel in 1..<count {
                let input = channels[channel]
                var energy = 0.0
                var combined = 0.0
                var cross = 0.0
                for i in range {
                    let x = Double(input[i])
                    let y = Double(mono[i])
                    energy += x * x
                    combined += y * y
                    cross += x * y
                }
                guard energy != 0 else { continue }
                active += 1
                let polarity: Float = cross < -0.5 * sqrt(energy * combined) ? -1 : 1
                for i in range { mono[i] += polarity * input[i] }
            }
            if active > 1 {
                for i in range { mono[i] /= Float(active) }
            }
        }
    }
}
