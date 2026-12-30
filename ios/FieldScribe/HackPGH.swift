import SwiftUI

struct HackPGH: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Support HackPGH")
                .font(Stage.heading)
                .accessibilityAddTraits(.isHeader)
            Text("Beebo is an open-source project from Digital Disconnections. We built it to support HackPGH, a makerspace in Pittsburgh.")
            Text("At HackPGH, neighbors can learn to weld, use a laser cutter or try 3D printing without buying their own equipment.")
            Text("If you can, please consider a small donation.")
            Button("Donate to HackPGH", systemImage: "arrow.up.right", action: donate)
                .buttonStyle(DeckButton(primary: true))
                .accessibilityHint("Opens HackPGH’s website in your browser.")
        }
        .fixedSize(horizontal: false, vertical: true)
        .alert("Couldn’t open the support page", isPresented: $failed) {}
    }

    private func donate() {
        guard let url = URL(string: "https://members.hackpgh.org/donate") else { return }
        openURL(url) { accepted in
            if accepted { dismiss() } else { failed = true }
        }
    }
}
