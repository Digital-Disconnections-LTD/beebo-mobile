import AVFoundation
import Foundation
import Observation

@MainActor @Observable
final class VoicePlayback {
    private(set) var player: AVAudioPlayer?
    private(set) var speed: Float = 1
    private(set) var playing = false
    private(set) var error: String?
    private(set) var cue: Double?
    private(set) var levels: [Float] = []
    @ObservationIgnored private var rendering: Task<Void, Never>?
    private var timings: [SpeechCue] = []
    @ObservationIgnored private var ownsSession = false
    @ObservationIgnored private var ticker: Task<Void, Never>?

    var duration: Double { player?.duration ?? 0 }
    var time: Double { player?.currentTime ?? 0 }

    func open(_ next: AVAudioPlayer?, entry: Entry) {
        close()
        player = next
        next?.enableRate = true
        next?.rate = speed
        updateTiming(entry)
        if next != nil {
            let url = entry.audio
            rendering = Task(priority: .utility) { [weak self] in
                guard let samples = try? await AudioEnvelope.shared.read(url), !Task.isCancelled else { return }
                self?.levels = samples
                self?.rendering = nil
            }
        }
    }

    func updateTiming(_ entry: Entry) {
        timings = entry.cues ?? []
        track()
    }

    func setSpeed(_ value: Float) {
        speed = value
        player?.rate = value
    }

    func seek(_ seconds: Double, play: Bool = false) {
        guard let player, seconds.isFinite else { return }
        player.currentTime = min(player.duration, max(0, seconds))
        track()
        if play && !playing { toggle() }
    }

    func toggle() {
        guard let player else { return }
        if player.isPlaying { pause(); return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            ownsSession = true
            if player.currentTime >= player.duration { player.currentTime = 0 }
            guard player.play() else { throw CocoaError(.fileReadUnknown) }
            error = nil
            playing = true
            ticker?.cancel()
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    guard self.player?.isPlaying == true else {
                        self.pause()
                        return
                    }
                    self.track()
                    do { try await Task.sleep(for: .milliseconds(170)) } catch { return }
                }
            }
        } catch {
            self.error = "Audio couldn’t play. Try again."
            pause()
        }
    }

    private func track() {
        let next = TranscriptIndex.activeCue(at: time, in: timings)
        if cue != next { cue = next }
    }

    func pause() {
        ticker?.cancel()
        ticker = nil
        player?.pause()
        playing = false
        if ownsSession {
            ownsSession = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func close() {
        pause()
        player = nil
        rendering?.cancel()
        rendering = nil
        levels = []
        timings = []
        cue = nil
        error = nil
    }
}
