import SwiftUI

struct AboutBeebo: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 18) {
                        Image("Mascot").resizable().scaledToFit().frame(width: 74).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Beebo").font(Stage.heading)
                            Text("Digital Disconnections").font(.subheadline)
                            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2")")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Text("Your recordings, transcripts and notes stay on this iPhone. Beebo transcribes in airplane mode. There’s no account or model to download.")
                    Text("Tap a timestamp to listen again. Clean tidies the words. Undo Clean brings back the original wording and keeps your line edits.")
                }
                Section {
                    HackPGH().padding(.vertical, 8)
                    if let link = URL(string: "https://github.com/Digital-Disconnections-LTD/beebo-mobile") {
                        Link("View source on GitHub", destination: link)
                    }
                }
                Section("Privacy and help") {
                    Text("Sharing the transcript leaves your notes out. Choose the option with notes to include them. Audio has its own share button.")
                    if let link = URL(string: "https://digitaldisconnections.com/apps/privacy.html#67-transcription") {
                        Link("Privacy policy", destination: link)
                    }
                    if let link = URL(string: "https://digitaldisconnections.com/apps/support.html#67-transcription") {
                        Link("Get help", destination: link)
                    }
                }
                Section("Made with") {
                    Text("Whistle by Cactus Compute. Speech detection by Silero and nVAD. The model and the audio processing run here on your phone.")
                    ForEach(["NOTICE", "APACHE-LICENSE", "SILERO-LICENSE"], id: \.self) { name in
                        if let url = Bundle.main.url(forResource: name, withExtension: "txt"),
                           let text = try? String(contentsOf: url, encoding: .utf8) {
                            let title = name == "NOTICE" ? "Credits" : (name == "APACHE-LICENSE" ? "Apache License 2.0" : "Silero license")
                            NavigationLink(title) {
                                ScrollView { Text(text).font(.footnote).textSelection(.enabled).padding() }
                                    .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                            }
                        }
                    }
                }
            }
            .navigationTitle("About Beebo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
