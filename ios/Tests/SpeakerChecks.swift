import Foundation

@main struct SpeakerChecks {
    @MainActor static func main() throws {
        let files = FileManager.default
        let root = Entry.folder
        precondition(CommandLine.arguments.contains("-DuoDemo"))
        precondition(root.path.hasPrefix(URL.temporaryDirectory.path))
        _ = try Entry.load()
        defer { try? files.removeItem(at: root) }
        let phrase = OfflineTranscript(cues: [
            .init(start: 0, end: 2, text: "Ship it Friday, no I mean Thursday."),
            .init(start: 2.037, end: 4, text: "Which box?"),
            .init(start: 4.1, end: 6, text: "This one."),
        ])
        var note = Entry(title: "Packing")
        note.notes = "Do not include this address."
        try note.accept(phrase)
        let original = note.transcript
        let defaults = TranscriptFormat.allCases.map { note.rendered($0) }
        precondition(defaults.allSatisfy { $0 != nil })
        try note.save()
        let journal = Journal(automatic: false)
        precondition(journal.entries.count == 1 && journal.entries[0].speakers == nil)
        for value in [" ", "\n", "\u{200d}", "Kai\u{202e}hidden", "Sam\0", String(repeating: "X", count: 49)] {
            journal.nameSpeaker(note.id, at: 0, name: value)
        }
        precondition(Entry.speakerName("عمر") == "عمر")
        precondition(Entry.speakerName("🧑🏾‍⚕️") == "🧑🏾‍⚕️")
        journal.nameSpeaker(note.id, at: 1, name: "Nobody")
        precondition(journal.entries[0].speakers == nil)
        journal.nameSpeaker(note.id, at: 4.1, name: "  North\n  Desk")
        journal.nameSpeaker(note.id, at: 2.037, name: "Mei 👋")
        journal.nameSpeaker(note.id, at: 0, name: "North Desk")
        let book = Journal(automatic: false)
        var item = book.entries[0]
        precondition(item.speakerOptions == ["North Desk", "Mei 👋"])
        precondition(item.transcript == original && item.cues == phrase.cues)
        precondition(
            item.exportText() == original && item.exportText(includingNotes: true) == original + "\n\n" + note.notes
        )
        precondition(TranscriptFormat.allCases.map { item.rendered($0) } == defaults)
        let labeled = "[North Desk] Ship it Friday, no I mean Thursday.\n[Mei 👋] Which box?\n[North Desk] This one."
        precondition(item.rendered(.txt, includingSpeakers: true) == labeled)
        precondition(
            item.rendered(.txt, includingNotes: true, includingSpeakers: true) == labeled + "\n\n" + item.notes)
        for format in TranscriptFormat.allCases {
            let body = item.rendered(format, includingSpeakers: true)!
            precondition(body.contains("North Desk") && body.contains("Mei 👋") && !body.contains("address"))
            if format.needsTiming {
                let named = item.rendered(format, includingNotes: true, includingSpeakers: true)!
                precondition(named == body && body.contains(" --> "))
            }
        }
        var other = Entry(title: "Second")
        other.editBody("Instructions.")
        var set = TranscriptSelection([item, other])
        set.toggle(other.id)
        set.toggle(item.id)
        precondition(set.combined!.contains(original))
        precondition(
            !set.combined!.contains("North Desk") && !set.combined!.contains("Mei")
                && !set.combined!.contains("address"))
        precondition(item.toggleClean())
        precondition(item.setSpeaker("Dispatch", at: 0))
        precondition(item.editCue(start: 2.037, text: "The green box?"))
        precondition(item.toggleClean())
        precondition(item.speakerOptions == ["Dispatch", "Mei 👋", "North Desk"])
        precondition(item.transcript.contains("Friday") && item.transcript.contains("green"))
        precondition(item.editCue(start: 2.037, text: " "))
        precondition(!item.rendered(.srt, includingSpeakers: true)!.contains("Mei"))
        precondition(!item.rendered(.txt, includingSpeakers: true)!.contains("Mei"))
        var replaced = item
        try replaced.accept(phrase)
        precondition(replaced.speakers == nil && item.speakers != nil)
        replaced = item
        replaced.editBody("An entirely new paragraph.")
        precondition(replaced.speakers == nil && replaced.cues == nil)
        book.nameSpeaker(item.id, at: 2.037, name: nil)
        let fresh = Journal(automatic: false)
        precondition(fresh.entries[0].speakers == [0: "North Desk", 4.1: "North Desk"])
        fresh.nameSpeaker(item.id, at: 0, name: nil)
        fresh.nameSpeaker(item.id, at: 4.1, name: nil)
        let cleared = try Entry.load()
        precondition(cleared[0].speakers == nil && cleared[0].transcript == original)
        var raw = try JSONSerialization.jsonObject(with: Data(contentsOf: item.metadata)) as! [String: Any]
        for broken: Any in [[0.0, "   ", 99.0, "unrelated"] as [Any], ["one": 18] as [String: Int]] {
            raw["speakers"] = broken
            try JSONSerialization.data(withJSONObject: raw).write(to: item.metadata)
            let saved = try Entry.load()[0]
            precondition(saved.speakers == nil && saved.cues == phrase.cues && saved.notes == item.notes)
        }
        print("Speaker names stay local to one recording and out of default exports.")
    }
}
