// Optional macOS host benchmark. Use only private manifests and redirect
// stdout to a private file. The output includes the recognized words.
import AVFoundation
import Foundation
import Synchronization

@main
struct Corpus {
    struct Clip: Decodable {
        let id: String
        let file: String
        let frames: Int
    }
    struct Row: Encodable {
        let id: String
        let language = "auto"
        let seconds: Double
        let sourceSeconds: Double
        let transcript: String
        let cues: [SpeechCue]
        let noSpeech: Bool
        let error: String?
    }

    static func main() async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let quiet = ProcessInfo.processInfo.environment["BEEBO_TEST_QUIET_RETRY"] == "1"
        let transcribe = quiet ? OfflineSpeech.transcribeQuietly : OfflineSpeech.transcribe
        var failed = false
        for path in CommandLine.arguments.dropFirst() {
            let manifest = URL(fileURLWithPath: path)
            let clips = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: manifest))
            precondition(!clips.isEmpty && Set(clips.map(\.id)).count == clips.count)
            for clip in clips {
                let url = URL(fileURLWithPath: clip.file, relativeTo: manifest.deletingLastPathComponent()).absoluteURL
                let sourceSeconds = try autoreleasepool {
                    let file = try AVAudioFile(forReading: url)
                    return Double(file.length) / file.processingFormat.sampleRate
                }
                precondition(abs(sourceSeconds - Double(clip.frames) / 16_000) < 0.0001)
                let updates = Mutex<[Double]>([])
                let start = ContinuousClock.now
                var cues = [SpeechCue]()
                var noSpeech = false
                var problem: String?
                do {
                    let result = try await transcribe(url) { value in
                        updates.withLock { $0.append(value) }
                    }
                    cues = result.cues
                    precondition(!cues.isEmpty)
                } catch OfflineSpeech.Failure.noSpeech {
                    noSpeech = true
                } catch {
                    problem = error.localizedDescription
                    failed = true
                }
                let elapsed = start.duration(to: .now).components
                var previous = 0.0
                for cue in cues {
                    precondition(cue.start >= previous && cue.end > cue.start && cue.end <= sourceSeconds)
                    precondition(!cue.text.isEmpty)
                    previous = cue.end
                }
                let values = updates.withLock { $0 }
                if problem == nil {
                    precondition(values.first == 0 && values.count <= 101 && (values.last == 1) == !noSpeech)
                    precondition(zip(values, values.dropFirst()).allSatisfy(<))
                }
                let row = Row(id: clip.id, seconds: Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18,
                              sourceSeconds: sourceSeconds, transcript: cues.map(\.text).joined(separator: " "),
                              cues: cues, noSpeech: noSpeech, error: problem)
                FileHandle.standardOutput.write(try encoder.encode(row) + Data([10]))
            }
        }
        if failed { exit(1) }
    }
}
