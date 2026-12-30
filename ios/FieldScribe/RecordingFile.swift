import AVFoundation
import Foundation

/// New microphone takes use mono PCM at the speech model's input rate.
/// A killed writer can leave two placeholder lengths in an otherwise complete
/// WAVE. Only named microphone reservations from a previous process qualify.
enum RecordingFile {
    static let session = UUID()
    static var settings: [String: Any] {
        [
            AVAudioFileTypeKey: kAudioFileWAVEType, AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false
        ]
    }

    // AVAudioFile reports the frames written so far even if the declared
    // WAVE extends farther. Wait for the same settlement deadline as a late
    // header before saving a shorter-than-declared take.
    static func incomplete(_ entry: Entry) -> Bool {
        guard entry.recordingSession == session, entry.fileExtension == "wav",
              let file = try? FileHandle(forReadingFrom: entry.audio) else { return false }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 12), header.count == 12,
            header.starts(with: "RIFF".utf8), header.suffix(4).elementsEqual("WAVE".utf8),
            let size = try? file.seekToEnd() else { return false }
        let declared = header.withUnsafeBytes {
            UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
        }
        return UInt64(declared) + 8 > size
    }

    static func repairIfNeeded(_ entry: Entry) throws -> Bool {
        guard let prior = entry.recordingSession, prior != session, entry.fileExtension == "wav",
            entry.duration == nil
        else { return false }
        let url = entry.audio
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink == false else { return false }
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        let total = try file.seekToEnd()
        guard total <= UInt64(UInt32.max), total >= 46 else { return false }
        try file.seek(toOffset: 0)
        guard let bytes = try file.read(upToCount: 65_536),
            let start = audioStart(in: bytes, size: Int(total)) else { return false }
        // The caller has the only writer. Leave partial frames and all samples
        // untouched. If a second interruption lands between writes, the next
        // launch can finish the operation with the updated outer RIFF size.
        let length = Int(total) & ~1
        guard length > start else { return false }
        func set(_ amount: Int, at offset: Int) throws {
            let bytes = withUnsafeBytes(of: UInt32(amount).littleEndian) { Data($0) }
            try file.seek(toOffset: UInt64(offset))
            try file.write(contentsOf: bytes)
        }
        try set(length - 8, at: 4)
        try set(length - start, at: start - 4)
        try file.synchronize()
        return true
    }

    // Restrict repair to the recorder's own PCM layout. Never infer a new
    // length for an imported, compressed or already finalized chunk.
    private static func audioStart(in data: Data, size: Int) -> Int? {
        guard data.count >= 44 else { return nil }
        func number(_ i: Int) -> Int {
            data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: i, as: UInt32.self))) }
        }
        func tag(_ i: Int) -> String { String(decoding: data[i..<(i + 4)], as: UTF8.self) }
        guard tag(0) == "RIFF", tag(8) == "WAVE" else { return nil }
        func smallNumber(_ i: Int) -> Int {
            data.withUnsafeBytes { Int(UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: i, as: UInt16.self))) }
        }
        var offset = 12
        var pcm = false
        while offset + 8 <= data.count {
            let name = tag(offset)
            let length = number(offset + 4)
            offset += 8
            // The prefix is bounded. Only the sample data is allowed to
            // extend past it, and that chunk must be the last in the file.
            if name != "data", length > data.count - offset { return nil }
            switch name {
            case "JUNK", "FLLR": break
            case "fmt ":
                guard !pcm, length == 16,
                    smallNumber(offset) == 1, smallNumber(offset + 2) == 1, // PCM, mono
                    number(offset + 4) == 16_000, number(offset + 8) == 32_000,
                    smallNumber(offset + 12) == 2, smallNumber(offset + 14) == 16
                else { return nil }
                pcm = true
            case "data":
                guard pcm else { return nil }
                let declared = number(4) + 8
                let end = size & ~1
                // Either the writer never updated the lengths, or a crash
                // interrupted the final flush. Already valid data stays intact.
                if length == 0, [8, offset, end].contains(declared) { return offset }
                if length > size - offset, (declared == offset + length || declared == end),
                   length.isMultiple(of: 2) { return offset }
                return nil
            default: return nil
            }
            offset += length + (length & 1)
        }
        return nil
    }
}
