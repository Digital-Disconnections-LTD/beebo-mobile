import AVFoundation
import SwiftUI

struct RecordingDeck: View {
    let journal: Journal
    let recorder: AVAudioRecorder
    @State private var history: [CGFloat] = []
    @State private var seconds: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Label(journal.paused ? "Paused" : "Recording",
                      systemImage: journal.paused ? "pause.circle" : "record.circle.fill")
                    .font(Stage.headline).foregroundStyle(Stage.honey)
                Spacer()
                if let n = journal.draft.marks?.count, n > 0 {
                    Label("\(n)", systemImage: "bookmark.fill")
                        .accessibilityLabel("Markers, \(n)")
                }
                Button("Add marker", systemImage: "bookmark", action: journal.markRecording)
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("marker")
            }

            Text(Stage.time(seconds)).font(.system(.largeTitle, design: .rounded, weight: .bold))
                .monospacedDigit().accessibilityLabel("Recording time")
                .accessibilityValue(Stage.time(seconds))
            if !reduceMotion {
                Canvas { context, size in
                    let n = max(1, Int(size.width / 6))
                    let step = size.width / CGFloat(n)
                    let points = history.suffix(n)
                    for i in 0..<n {
                        let at = i - (n - points.count)
                        let value = at >= 0 ? points[points.startIndex + at] : 0
                        let h = max(3, value * size.height)
                        let box = CGRect(x: (CGFloat(i) + 0.14) * step,
                                         y: (size.height - h) / 2, width: step * 0.6, height: h)
                        context.fill(Path(roundedRect: box, cornerRadius: 3),
                                     with: .color(at < 0 ? .white.opacity(0.25) : Stage.honey))
                    }
                }
                .frame(height: 68)
                .accessibilityHidden(true)
            }
            let stack = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            stack {
                Button(journal.paused ? "Resume" : "Pause", systemImage: journal.paused ? "mic.fill" : "pause.fill",
                       action: journal.pauseOrResume)
                    .buttonStyle(DeckButton())
                    .accessibilityIdentifier("pause")
                Button("Finish", systemImage: "stop.fill") { journal.stop() }
                    .buttonStyle(DeckButton(primary: true))
                    .accessibilityHint("Save the recording and start transcribing.")
                    .accessibilityIdentifier("finish")
            }
            Text("Leaving Beebo saves this recording.").font(.footnote).foregroundStyle(.white.opacity(0.84))
        }
        .task(id: journal.paused) {
            guard !journal.paused else { return }
            while !Task.isCancelled && recorder.isRecording {
                seconds = recorder.currentTime
                if !reduceMotion {
                    recorder.updateMeters()
                    let level = Double(recorder.averagePower(forChannel: 0))
                    history.append(level.isFinite ? max(0, min(1, (level + 55) / 52)) : 0)
                    if history.count > 130 { history.removeFirst(history.count - 130) }
                }
                try? await Task.sleep(for: reduceMotion ? .milliseconds(250) : .milliseconds(80))
            }
        }
    }
}
