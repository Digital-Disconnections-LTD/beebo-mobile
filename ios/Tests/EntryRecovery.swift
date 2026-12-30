import Foundation
import AVFoundation
@main struct Recovery {
    static func main() throws {
        precondition(CommandLine.arguments.contains("-DuoDemo"))
        let root = Entry.folder
        precondition(root.path.hasPrefix(URL.temporaryDirectory.path))
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try Entry.load()
        precondition(first.isEmpty)
        var good = Entry()
        good.title = "田園"
        good.notes = String(repeating:"field ",count:8000)
        good.transcript = "First\nSecond"
        try good.save()
        let second = try Entry.load()
        precondition(second == [good] && good.text.contains("Second"))
        let broken = Entry()
        try Data("[bad".utf8).write(to: broken.metadata)
        try Data("bad".utf8).write(to: broken.audio)
        do {
            _ = try AVAudioFile(forReading:broken.audio)
            fatalError("invalid audio accepted")
        } catch { print("Unreadable audio rejected") }
        do {
            let loaded = try Entry.load()
            precondition(loaded == [good])
            print("Healthy note remains accessible")
        } catch { print("FAIL one corrupt JSON hides all healthy notes"); exit(1) }
        precondition(FileManager.default.fileExists(atPath: broken.metadata.path))
        var fields = try JSONSerialization.jsonObject(with: Data(contentsOf: good.metadata)) as! [String: Any]
        fields["marks"] = [3.0, 3.0, 1.0, 9.75, -0.1]
        fields["duration"] = 5.0
        fields["bookmarked"] = ["y"]
        fields["cues"] = [["start": "oops"]]
        fields["beforeClean"] = ["cues": [[1, 2]]]
        try JSONSerialization.data(withJSONObject: fields).write(to: good.metadata)
        let repaired = try Entry.load()
        precondition(repaired.count == 1 && repaired[0].transcript == good.transcript)
        precondition(repaired[0].id == good.id && repaired[0].notes == good.notes)
        precondition(repaired[0].cues == nil && repaired[0].beforeClean == nil && repaired[0].bookmarked == nil)
        precondition(repaired[0].marks == [1.0, 3.0])
        print("Damaged optional data never hides the readable original or invents a timestamp.")

        // 1.1 copied the extension directly from the file provider. Some real
        // provider names do not meet 1.2's stricter rule for new imports.
        for suffix in ["pcm-wave", "audio_1", "音声", "", String(repeating: "a", count: 30)] {
            let old = Entry(title: "Earlier take", transcript: "Words", notes: "Private", fileExtension: suffix)
            precondition(!Entry.validExtension(suffix))
            do {
                try old.save()
                fatalError("Created a new reservation for a legacy-only extension")
            } catch CocoaError.fileWriteInvalidFileName {}
            try JSONEncoder().encode(old).write(to: old.metadata)
            let untouched = Data([1, 3, 5, 7])
            try untouched.write(to: old.audio)
            guard var note = try Entry.load().first(where: { $0.id == old.id }) else {
                fatalError("Upgrade hid a legacy note with suffix \(suffix)")
            }
            precondition(note == old)
            note.title = "After update"
            try note.save()
            let reopened = try Entry.load()
            let savedBytes = try Data(contentsOf: note.audio)
            precondition(reopened.contains(note) && savedBytes == untouched)
        }
        for unsafe in ["JSON", "json", "JsOn", "../wav", "dir/file", "x.wav", ".", "a\\b", "\n", " ", ".m4a", String(repeating: "a", count: 219)] {
            let bad = Entry(fileExtension: unsafe)
            let data = try JSONEncoder().encode(bad)
            try data.write(to: bad.metadata)
            let loaded = try Entry.load()
            precondition(!loaded.contains(where: { $0.id == bad.id }))
            do {
                try bad.save()
                fatalError("Rewrote an unsafe legacy entry")
            } catch CocoaError.fileWriteInvalidFileName {}
            let raw = try Data(contentsOf: bad.metadata)
            precondition(raw == data)
        }
        print("Legacy notes reopen and save in place. Invalid companion paths remain unavailable.")
    }
}
