import AVFoundation
import Darwin
import Foundation

/// Exercise a full-length local file without allocating a full-length buffer.
/// Use a standalone Mac process so ru_maxrss isn't shared with other tests.
@main
enum ImportSpace {
    static func main() throws {
        let files = FileManager.default
        let folder = Entry.folder
        let scratch = URL.temporaryDirectory
        precondition(CommandLine.arguments.contains("-DuoDemo") && folder.path.hasPrefix(scratch.path))
        _ = try Entry.load()
        let file = scratch.appending(path: "\(UUID()).wav")
        defer {
            try? files.removeItem(at: folder)
            try? files.removeItem(at: file)
        }

        let seconds = 1_800
        let writer = try AVAudioFile(forWriting: file, settings: RecordingFile.settings)
        let block = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 16_000)!
        block.frameLength = 16_000
        for i in 0..<16_000 { block.floatChannelData!.pointee[i] = Float(i % 256) / 512 }
        for _ in 0..<seconds { try writer.write(from: block) }
        writer.close()

        let initial = peak()
        let batch = ImportBatch(urls: [file, file])
        try batch.persist()
        let one = batch.remaining[0]
        let imported = try one.materialize(from: file, automatic: false)
        precondition(imported.duration == Double(seconds))
        // Model a crash after the audio rename but before the note commit.
        try files.removeItem(at: imported.metadata)
        let replay = try one.materialize(from: nil, automatic: false)
        precondition(replay.id == imported.id && replay.duration == imported.duration)
        let growth = peak() - initial
        // Four 57.6 MB passes. Even retaining two complete inputs exceeds
        // this allowance. Ordinary playback and recognition have separate tests.
        print("Working set growth after fingerprint, copy and replay:", growth, "bytes")
        precondition(growth < 96 * 1024 * 1024, "File length leaked into the import working set")
    }

    private static func peak() -> Int {
        var info = rusage()
        precondition(getrusage(RUSAGE_SELF, &info) == 0)
        return Int(info.ru_maxrss)
    }
}
