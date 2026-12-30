// Host test recorder. The app target never includes these doubles.
import Foundation
import AVFoundation

@MainActor enum AVAudioApplication {
    static var delay = false
    static var permission: CheckedContinuation<Bool, Never>?
    static func requestRecordPermission() async -> Bool {
        if delay { return await withCheckedContinuation { permission = $0 } }
        return true
    }
}

@MainActor struct AVAudioSession {
    static var deactivations = 0
    enum Category { case record }
    static func sharedInstance() -> Self { Self() }
    func setCategory(_ category: Category) throws {}
    func setActive(_ active: Bool) throws {
        if !active { Self.deactivations += 1 }
    }
}

protocol AVAudioRecorderDelegate: AnyObject, Sendable {
    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool)
    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?)
}

@MainActor final class AVAudioRecorder {
    enum Outcome { case failedStart, empty, unavailable, playable }
    static var outcome = Outcome.failedStart
    static var attempts = 0
    static let source = URL(fileURLWithPath: CommandLine.arguments.last!)
    weak var delegate: (any AVAudioRecorderDelegate)?
    private(set) var stops = 0
    var isMeteringEnabled = false
    var currentTime: TimeInterval = 0
    var isRecording = false
    func prepareToRecord() -> Bool { true }
    func pause() { isRecording = false }

    let url: URL

    init(url: URL, settings: [String: Any]) throws {
        Self.attempts += 1
        self.url = url
        try Data().write(to: url)
    }
    func record() -> Bool {
        precondition(delegate != nil)
        isRecording = Self.outcome != .failedStart
        return isRecording
    }
    func stop() {
        stops += 1
        isRecording = false
        if Self.outcome == .unavailable {
            try! Data("unreadable".utf8).write(to: url)
        } else if Self.outcome == .playable {
            try! Data(contentsOf: Self.source).write(to: url)
        }
    }
}
