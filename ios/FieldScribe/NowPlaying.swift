import SwiftUI

struct NowPlaying: View {
    let player: VoicePlayback
    let onFollow: () -> Void
    let following: Bool
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        HStack(spacing: 10) {
            Button(player.playing ? "Pause playback" : "Resume playback",
                   systemImage: player.playing ? "pause.fill" : "play.fill", action: player.toggle)
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .foregroundStyle(Stage.ink)
                .background(Stage.honey, in: .circle)
                .accessibilityIdentifier("mini-play")
            TimelineView(.periodic(from: .now, by: player.playing ? 0.25 : 1)) { _ in
                Text(Stage.time(player.time)).font(.subheadline.monospacedDigit().bold())
                    .minimumScaleFactor(0.75).lineLimit(1)
            }
            Spacer(minLength: 0)
            if player.cue != nil {
                Button(action: onFollow) {
                    ViewThatFits {
                        Label(following ? "Current line" : "Follow", systemImage: "text.line.first.and.arrowtriangle.forward")
                            .fixedSize()
                        Image(systemName: "text.line.first.and.arrowtriangle.forward")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Stage.honey)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
                }
                .accessibilityLabel("Follow the current line")
                .accessibilityIdentifier("follow")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .foregroundStyle(.white)
        .background(Stage.deck, in: .rect(cornerRadius: 20))
    }
}
