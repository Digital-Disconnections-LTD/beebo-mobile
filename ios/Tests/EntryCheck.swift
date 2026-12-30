import Foundation

@main struct EntryCheck {
    static func main() throws {
        var note = Entry()
        note.title = "Garden project"
        note.notes = "Call Sam"
        note.transcript = "We need more flowers."
        note.fileExtension = "wav"
        let decoded = try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(note))
        precondition(decoded == note)
        precondition(decoded.text == "Garden project\n\nWe need more flowers.\n\nCall Sam")
        precondition(decoded.audio.lastPathComponent == note.id.uuidString + ".wav")
        precondition(decoded.metadata.lastPathComponent == note.id.uuidString + ".json")
        precondition(Entry().metadata != decoded.metadata)
        print("Entry round trip, share text and file identity passed.")
    }
}
