import Foundation

@main struct FindChecks {
    static func main() throws {
        let cues: [SpeechCue] = [
            .init(start: 0.3, end: 2.0, text: "💡 Visit the Café"),
            .init(start: 3.2, end: 4.5, text: "tomorrow with your café card"),
            .init(start: 4.5, end: 6.0, text: "Call Ana.")
        ]
        var note = Entry(title: "Travel", notes: "Own CAFE notes and Café")
        try note.accept(.init(cues: cues))
        let found = TranscriptIndex(note, matching: "  cafe\n")
        precondition(found.matches.count == 4 && found.matches[0].firstTime == 0.3)
        precondition(found.matches[1].firstTime == 3.2 && found.matches[2].source == .notes)
        precondition(found.excerpt(for: found.matches[0]).hasPrefix("💡 Visit"))
        precondition(found.excerpt(for: found.matches[3]) == note.notes)
        let split = TranscriptIndex(note, matching: "CAFE tomorrow")
        precondition(split.matches.count == 1)
        let match = split.matches[0]
        precondition(split.portion(of: match, in: cues[0]) == NSRange(location: 13, length: 4))
        precondition(split.portion(of: match, in: cues[1]) == NSRange(location: 0, length: 8))
        precondition(split.portion(of: match, in: cues[2]) == nil)
        precondition(split.matches.first?.firstTime == 0.3)
        precondition(TranscriptIndex(note, matching: "  ").matches.isEmpty)
        precondition(TranscriptIndex(note, matching: "🍀").matches.isEmpty)
        precondition(note.editCue(start: 3.2, text: ""))
        let changed = TranscriptIndex(note, matching: "café Call")
        precondition(changed.matches.count == 1)
        precondition(changed.portion(of: changed.matches[0], in: cues[2]) == NSRange(location: 0, length: 4))
        note.editBody("One day and another DAY")
        let untimed = TranscriptIndex(note, matching: "day")
        precondition(untimed.matches.count == 2 && untimed.matches[1].firstTime == nil)
        for (time, expected): (Double, Double?) in [
            (-1,nil), (0,nil), (0.3,0.3), (1.9,0.3), (2,nil), (3.0,nil), (3.2,3.2), (4.5,4.5),
            (6,nil), (.nan,nil), (.infinity,nil)
        ] {
            precondition(TranscriptIndex.activeCue(at: time, in: cues) == expected)
        }
        let first = Entry(title: "🗂 Work\n on Tuesday", transcript: "First & quiet.", notes: "PRIVATE")
        var other = Entry(title: " ", transcript: "Second", notes: "KEEP OUT")
        let missing = Entry(notes: "No transcript")
        var chosen = TranscriptSelection([first, other, first, missing])
        precondition(chosen.items.count == 2 && chosen.combined == nil)
        chosen.toggle(other.id)
        chosen.toggle(missing.id)
        precondition(chosen.order == [other.id] && chosen.combined == nil)
        chosen.toggle(first.id)
        other.transcript = "NEW RESULT"
        precondition(chosen.combined == "1. Voice note\n\nSecond\n\n\n2. 🗂 Work on Tuesday\n\nFirst & quiet.")
        chosen.toggle(other.id)
        chosen.toggle(other.id)
        precondition(chosen.combined == "1. 🗂 Work on Tuesday\n\nFirst & quiet.\n\n\n2. Voice note\n\nSecond")
        print("Combined transcripts preserve selected order, exclude private notes and ignore later completions")
        var reportNote = Entry(title: "Café́ plan", notes: String(repeating: "☘️ 先\r\n", count: 14_000)
                               + "one Café   \r\n\tＴＯＤＡＹ end")
        let final = TranscriptIndex(reportNote, matching: "CAFE   today")
        precondition(final.matches.count == 1 && final.matches[0].source == .notes)
        precondition(final.matches[0].range.location > 68_000)
        precondition((reportNote.notes as NSString).substring(with: final.matches[0].range)
                     == "Café   \r\n\tＴＯＤＡＹ")
        precondition(TranscriptIndex.Phrase("cafe today").matches(reportNote))
        precondition(!TranscriptIndex.Phrase("cafe tomorrow").matches(reportNote))
        precondition(!TranscriptIndex.Phrase("plan one").matches(Entry(title: "Plan", notes: "One")))
        precondition(TranscriptIndex.Phrase("ana tree").first(in: "banana tree") == NSRange(location: 3, length: 8))
        precondition(TranscriptIndex.Phrase("tree house").first(in: "treehouse") == nil)
        precondition(TranscriptIndex.Phrase("MUSÉE").first(in: "Muse\u{301}e") == NSRange(location: 0, length: 6))
        let brokenAcross = [
            SpeechCue(start: 0, end: 0.7, text: "First ⚡️, cafe\u{301}\n"),
            SpeechCue(start: 2.1, end: 2.8, text: " \n today and"),
            SpeechCue(start: 6.0, end: 9.0, text: "   tomorrow")
        ]
        try reportNote.accept(OfflineTranscript(cues: brokenAcross))
        let phrase = TranscriptIndex(reportNote, matching: "café today AND tomorrow")
        precondition(phrase.matches.count == 1 && phrase.matches[0].firstTime == 0)
        let hits = brokenAcross.compactMap { phrase.portion(of: phrase.matches[0], in: $0) }
        precondition(hits.count == 3)
        for (i, part) in hits.enumerated() {
            precondition(Range(part, in: brokenAcross[i].text) != nil)
        }
        print("Deep notes, exact UTF-16 highlighting, split white space, accents, width and overlapping terms passed.")
        var marathon = Entry()
        let many = (0..<7_200).map { SpeechCue(start: Double($0), end: Double($0) + 0.8, text: "Hello test number \($0)") }
        try marathon.accept(.init(cues: many))
        let start = ContinuousClock.now
        let report = TranscriptIndex(marathon, matching: "hello")
        precondition(report.matches.count == many.count && report.matches.last?.firstTime == 7199)
        print("7,200 results in \(start.duration(to: .now)), plus quiet gaps, international text, multiple hits and split phrases")
    }
}
