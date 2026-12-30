import SwiftUI

struct WaveTrack: View {
    let samples: [Float]
    let progress: Double
    var tint = Stage.honey
    var quiet: Color = .white.opacity(0.43)
    var playhead = false
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        Canvas { context, size in
            guard !samples.isEmpty, size.width > 0, size.height > 0 else { return }
            let count = min(samples.count, max(1, Int(size.width / 4.2)))
            let step = size.width / CGFloat(count)
            let extent = max(0, min(1, progress)) * size.width
            for bar in 0..<count {
                let first = bar * samples.count / count
                let last = (bar + 1) * samples.count / count
                let peak = CGFloat(samples[first..<last].max() ?? 0)
                let height = min(size.height, max(3, peak * size.height))
                let rect = CGRect(x: (CGFloat(bar) + 0.16) * step, y: (size.height - height) / 2,
                                  width: step * 0.68, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 2),
                             with: .color(rect.midX <= extent ? tint : quiet))
            }
            if playhead {
                let x = max(1.5, min(size.width - 1.5, extent))
                let line = CGRect(x: x - 1.5, y: 0, width: 3, height: size.height)
                context.fill(Path(roundedRect: line, cornerRadius: 1.5), with: .color(.white))
            }
        }
        .scaleEffect(x: direction == .rightToLeft ? -1 : 1, y: 1)
        .accessibilityHidden(true)
    }
}

struct TimelineScrubber: View {
    let levels: [Float]
    let current: Double
    let duration: Double
    @Binding var position: Double
    let editing: (Bool) -> Void
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        Group {
            if levels.isEmpty || duration <= 0 {
                fallback
            } else {
                GeometryReader { space in
                    WaveTrack(samples: levels, progress: current / duration, playhead: true)
                        .frame(height: 35)
                        .frame(maxHeight: .infinity)
                        .contentShape(.rect)
                        .onTapGesture { point in
                            move(point.x, width: space.size.width)
                            editing(false)
                        }
                        .simultaneousGesture(DragGesture(minimumDistance: 7)
                            .onChanged { event in
                                guard abs(event.translation.width) > abs(event.translation.height) else { return }
                                editing(true)
                                move(event.location.x, width: space.size.width)
                            }
                            .onEnded { _ in editing(false) })
                        .accessibilityRepresentation { fallback }
                }
                .frame(height: 48)
            }
        }
    }

    private func move(_ x: CGFloat, width: CGFloat) {
        guard width > 0 else { return }
        let part = min(1, max(0, x / width))
        position = (direction == .rightToLeft ? 1 - part : part) * duration
    }

    private var fallback: some View {
        Slider(value: $position, in: 0...max(0.01, duration), onEditingChanged: editing)
            .tint(Stage.honey)
            .accessibilityLabel("Playback position")
            .accessibilityValue(Stage.time(current))
            .accessibilityIdentifier("scrub")
    }
}
