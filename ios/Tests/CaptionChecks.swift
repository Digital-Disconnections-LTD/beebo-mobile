import Foundation

@main struct CaptionChecks {
    static func main() throws {
        let cases = [
            "Math 1 < 2 & 3 > 2",
            "Renée & Co. • tea < $5",
            "A&B, 4<5, 7>4",
            "Plainer <b>type</b>",
            "Keep {\\pos(10,5)} \\N {plain}",
            "2026-11-02 --> 2026-11-19",
            "ねこが好き 🐱",
        ]
        let cues = cases.enumerated().map {
            CaptionCue(start: Double($0.offset), end: Double($0.offset + 1), text: $0.element)
        }
        let srt = TranscriptFormat.srt.render(text: "", cues: cues)
        let vtt = TranscriptFormat.vtt.render(text: "", cues: cues)
        for line in cases.prefix(3) { precondition(srt.contains(line)) }
        precondition(!srt.contains("<b>") && !srt.contains("{\\") && !srt.contains("\\N"))
        precondition(srt.replacingOccurrences(of: "\u{2060}", with: "").contains(cases[4]))
        precondition(vtt.hasPrefix("WEBVTT\n\n00:00:00.000 --> 00:00:01.000\n"))
        precondition(vtt.contains("1 &lt; 2 &amp; 3 &gt; 2") && !vtt.contains("<b>"))
        precondition(!vtt.contains("2026-11-02 --> 2026-11-19"))
        let hostile = [CaptionCue(start: 0, end: 0.005, text: "One\r\n\r\n2\n \nnext words")]
        let escaped = TranscriptFormat.srt.render(text: "", cues: hostile)
        precondition(escaped == "1\n00:00:00,000 --> 00:00:00,005\nOne 2 next words\n\n")
        precondition(ExportName.stem("  . .  ", fallback: "Recording") == "Recording")
        precondition(ExportName.stem("Call / Pat: 2", fallback: "Recording") == "Call - Pat- 2")
        precondition(ExportName.stem("🌻Garden\ntalk", fallback: "Recording") == "🌻Garden-talk")
        precondition(ExportName.stem(String(repeating: "🥰", count: 120), fallback: "Recording") == "Recording")
        if let target = ProcessInfo.processInfo.environment["BEEBO_CAPTIONS"] {
            let url = URL(fileURLWithPath: target, isDirectory: true)
            try Data(srt.utf8).write(to: url.appending(path: "checked.srt"))
            try Data(vtt.utf8).write(to: url.appending(path: "checked.vtt"))
            try Data(cases.joined(separator: "\n").utf8).write(to: url.appending(path: "expected.txt"))
        }
        print("Plain SubRip, escaped WebVTT, literal markup, Unicode and file names passed.")
    }
}
