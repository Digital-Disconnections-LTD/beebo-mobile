import SwiftUI

struct PlaybackControls: View {
    let player: VoicePlayback
    let entry: Entry
    let journal: Journal
    @Environment(\.dynamicTypeSize) private var type
    @State private var scrub: Double?

    var body: some View {
        VStack(spacing: 10) {
            if player.player != nil {
                TimelineView(.periodic(from: .now, by: player.playing ? 0.20 : 1)) { _ in
                    let current = scrub ?? player.time
                    VStack(spacing: 0) {
                        TimelineScrubber(levels: player.levels, current: current, duration: player.duration,
                                         position: position, editing: finishScrub)
                        HStack {
                            Text(Stage.time(current))
                            Spacer()
                            Text(Stage.time(player.duration.rounded()))
                        }
                        .font(.caption.monospacedDigit().weight(.medium))
                    }
                }
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
                layout {
                    HStack(spacing: 6) {
                        Button("Back 10 seconds", systemImage: "gobackward.10") { player.seek(player.time - 10) }
                            .frame(minWidth: 44, minHeight: 44)
                        Button(player.playing ? "Pause playback" : "Play recording", systemImage: player.playing ? "pause.fill" : "play.fill",
                               action: player.toggle)
                            .frame(width: 52, height: 52)
                            .foregroundStyle(Stage.ink)
                            .background(Stage.honey, in: .circle)
                            .accessibilityIdentifier("play")
                        Button("Forward 10 seconds", systemImage: "goforward.10") { player.seek(player.time + 10) }
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .labelStyle(.iconOnly)
                    .font(.title3.weight(.semibold))
                    if !type.isAccessibilitySize { Spacer(minLength: 0) }
                    HStack(spacing: 6) {
                        Button("Toggle marker", systemImage: "bookmark") { journal.mark(entry.id, at: player.time) }
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                        Menu {
                            ForEach([Float(0.75), 1, 1.25, 1.5, 1.75, 2], id: \.self) { rate in
                                Button {
                                    player.setSpeed(rate)
                                } label: {
                                    if player.speed == rate {
                                        Label("\(rate.formatted())×", systemImage: "checkmark")
                                    } else {
                                        Text("\(rate.formatted())×")
                                    }
                                }
                            }
                        } label: {
                            Text("\(player.speed.formatted())×")
                                .font(.subheadline.monospacedDigit().weight(.bold))
                                .padding(.horizontal, 6)
                                .frame(minWidth: 48, minHeight: 44)
                                .background(.white.opacity(0.12), in: .rect(cornerRadius: 13))
                        }
                        .accessibilityLabel("Playback speed")
                        .accessibilityValue("\(player.speed.formatted())×")
                    }
                }
                if let marks = entry.marks, !marks.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(marks, id: \.self) { mark in
                                Button(Stage.time(mark), systemImage: "bookmark.fill") { player.seek(mark, play: true) }
                                    .font(.subheadline.monospacedDigit().bold())
                                    .foregroundStyle(Stage.honey)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .padding(.horizontal, 7)
                                    .contextMenu { Button("Remove marker", role: .destructive) { journal.mark(entry.id, at: mark) } }
                                    .accessibilityAction(named: "Remove marker") { journal.mark(entry.id, at: mark) }
                            }
                        }
                    }
                }
                if let error = player.error { Text(error).font(.footnote) }
            } else {
                Text("Audio unavailable").font(Stage.headline)
                Button("Retry loading audio") { player.open(journal.loadPlayer(for: entry.id), entry: entry) }
                    .buttonStyle(DeckButton())
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity)
        .background(Stage.deck, in: .rect(cornerRadius: 23))
        .foregroundStyle(.white)
        .tint(.white)
    }

    private var position: Binding<Double> {
        Binding(get: { scrub ?? player.time }, set: { seconds in
            scrub = seconds
            player.seek(seconds)
        })
    }

    private func finishScrub(_ isEditing: Bool) {
        if !isEditing { scrub = nil }
    }
}
