import Foundation

struct Entry: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var created = Date()
    var title = "Voice note"
    var transcript = ""
    var notes = ""
    var fileExtension = "m4a"

    // Missing keys mean a 1.1 note. No database upgrade or audio rename is needed.
    var duration: Double?
    private(set) var cues: [SpeechCue]?
    private(set) var beforeClean: TranscriptVersion?
    var bookmarked: Bool?
    var marks: [Double]?
    // A person can name a passage without changing its words or its timing.
    // Start times are unique within this entry. No names follow a new transcript.
    private(set) var speakers: [Double: String]?
    // Only an in-progress microphone reservation carries a process ID.
    var recordingSession: UUID?
    // Absent in older reservations. Preserve those if a title's origin is uncertain.
    var reservationTitle: String?
    // Committed clips can request their first transcription after a restart.
    // Older notes, deliberate stops and typed text stay idle.
    var pendingTranscription: Bool?

    struct TranscriptVersion: Codable, Equatable, Sendable {
        let text: String
        let cues: [SpeechCue]?
    }

    static let folder: URL = {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if let key = environment["BEEBO_TEST_NOTEBOOK"], let id = UUID(uuidString: key) {
            return URL.temporaryDirectory.appending(path: "BeeboUITest-" + id.uuidString, directoryHint: .isDirectory)
        }
        if environment["XCTestConfigurationFilePath"] != nil || ProcessInfo.processInfo.arguments.contains("-DuoDemo") {
            return URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        }
        #endif
        return URL.applicationSupportDirectory.appending(path: "Journal", directoryHint: .isDirectory)
    }()

    static func validExtension(_ value: String) -> Bool {
        (1...24).contains(value.utf8.count) && value.lowercased() != "json" &&
            value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
    }

    var audio: URL { Self.folder.appending(path: id.uuidString).appendingPathExtension(fileExtension) }
    var metadata: URL { Self.folder.appending(path: id.uuidString).appendingPathExtension("json") }

    // For local search only. Sharing uses exportText so private notes stay out by default.
    var text: String { [title, transcript, notes].joined(separator: "\n\n") }
    var displayTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Voice note" : title
    }
    var hasText: Bool { !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var hasTiming: Bool { hasText && cues?.isEmpty == false }

    func exportText(includingNotes: Bool = false) -> String {
        guard includingNotes else { return transcript }
        return [transcript, notes].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
    }

    static func speakerName(_ raw: String) -> String? {
        // Each label occupies one line, including when pasted from another app.
        let tidy = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !tidy.isEmpty, tidy.utf8.count <= 192, tidy.count <= 48,
              tidy.unicodeScalars.contains(where: {
                  CharacterSet.alphanumerics.contains($0) || CharacterSet.symbols.contains($0)
                      || CharacterSet.punctuationCharacters.contains($0)
              }),
              !tidy.unicodeScalars.contains(where: {
                  let v = $0.value
                  return v < 32 || (127...159).contains(v) || (0x202a...0x202e).contains(v)
                      || (0x2066...0x2069).contains(v) || (0x200e...0x200f).contains(v)
                      || v == 0x200b || v == 0xfeff || v == 0x061c
              }) else { return nil }
        return tidy
    }

    var speakerOptions: [String] {
        guard let speakers else { return [] }
        var used: Set<String> = []
        return speakers.keys.sorted().compactMap { key in
            guard let value = speakers[key], used.insert(value).inserted else { return nil }
            return value
        }
    }

    mutating func setSpeaker(_ name: String?, at start: Double) -> Bool {
        guard let cues, cues.contains(where: { $0.start == start }) else { return false }
        var updated = speakers ?? [:]
        if let name {
            guard let value = Self.speakerName(name), updated[start] != value else { return false }
            updated[start] = value
        } else {
            guard updated.removeValue(forKey: start) != nil else { return false }
        }
        speakers = updated.isEmpty ? nil : updated
        return true
    }

    private func line(_ cue: SpeechCue, withNames: Bool) -> String {
        guard withNames, let speaker = speakers?[cue.start],
              !cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return cue.text }
        return "[\(speaker)] \(cue.text)"
    }

    func exportText(includingNotes: Bool, includingSpeakers: Bool) -> String {
        guard includingSpeakers, speakers != nil, let cues else { return exportText(includingNotes: includingNotes) }
        let labeled = cues.map { line($0, withNames: true) }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
        if !includingNotes || notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return labeled }
        return labeled.isEmpty ? notes : labeled + "\n\n" + notes
    }

    func rendered(_ format: TranscriptFormat, includingNotes: Bool = false, includingSpeakers: Bool = false) -> String? {
        guard !format.needsTiming || hasTiming else { return nil }
        let text = exportText(includingNotes: includingNotes && !format.needsTiming,
                              includingSpeakers: includingSpeakers)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let timed = format.needsTiming ? (cues ?? []).map {
            CaptionCue(start: $0.start, end: $0.end, text: line($0, withNames: includingSpeakers))
        } : []
        let output = format.render(text: text, cues: timed)
        return output.isEmpty ? nil : output
    }

    mutating func accept(_ result: OfflineTranscript) throws {
        guard Self.valid(result.cues), !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw CocoaError(.fileReadCorruptFile) }
        pendingTranscription = nil
        transcript = result.text
        cues = result.cues
        speakers = nil
        beforeClean = nil
    }

    private static func valid(_ values: [SpeechCue]) -> Bool {
        var cursor = 0.0
        for cue in values {
            guard cue.start.isFinite, cue.end.isFinite, cue.start >= cursor, cue.end > cue.start,
                  cue.end < 100_000 * 3600 else { return false }
            cursor = cue.end
        }
        return !values.isEmpty
    }

    mutating func editBody(_ newText: String) {
        guard newText != transcript else { return }
        pendingTranscription = nil
        transcript = newText
        // A free-form replacement has no reliable mapping to the old audio.
        cues = nil
        speakers = nil
        beforeClean = nil
    }

    @discardableResult
    mutating func editCue(start: Double, text newText: String) -> Bool {
        guard let i = cues?.firstIndex(where: { $0.start == start }), let previous = cues?[i],
              previous.text != newText else { return false }
        cues?[i] = SpeechCue(start: start, end: previous.end, text: newText)
        transcript = Self.join(cues ?? [])
        // Undo Clean never discards a correction that came afterwards.
        if let previous = beforeClean, var original = previous.cues,
           original.indices.contains(i), original[i].start == start {
            original[i] = SpeechCue(start: start, end: original[i].end, text: newText)
            beforeClean = original == cues ? nil : .init(text: Self.join(original), cues: original)
        }
        return true
    }

    private static func join(_ lines: [SpeechCue]) -> String {
        lines.map(\.text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: " ")
    }

    // Preserve cue boundaries and the raw words. Never guess which timestamp to
    // attach to a correction that would span two separate speech segments.
    mutating func toggleClean() -> Bool {
        if let beforeClean {
            transcript = beforeClean.text
            cues = beforeClean.cues
            self.beforeClean = nil
            return true
        }
        let copy = TranscriptVersion(text: transcript, cues: cues)
        func cleaned(_ text: String) -> String {
            TextTools.render(text, mode: .clean, language: "auto", rules: [])
        }
        if let cues {
            let lines = cues.map { SpeechCue(start: $0.start, end: $0.end, text: cleaned($0.text)) }
            let text = Self.join(lines)
            guard text != transcript, !text.isEmpty else { return false }
            self.cues = lines
            transcript = text
        } else {
            let text = cleaned(transcript)
            guard text != transcript, !text.isEmpty else { return false }
            transcript = text
        }
        beforeClean = copy
        return true
    }

    // Earlier versions used the provider's suffix verbatim. A local note
    // with a safe, older name can still be opened and edited. New recording
    // reservations and imports continue to use validExtension.
    private var hasLegacyCompanionName: Bool {
        let suffix = fileExtension
        guard suffix.utf8.count <= 218, suffix.caseInsensitiveCompare("json") != .orderedSame,
              suffix.unicodeScalars.allSatisfy({
                  !CharacterSet.controlCharacters.contains($0) && !"/\\.:".unicodeScalars.contains($0)
              }) else { return false }
        let name = suffix.isEmpty ? id.uuidString : id.uuidString + "." + suffix
        let file = audio
        return file.lastPathComponent == name && file.pathExtension == suffix &&
            file.deletingLastPathComponent().standardizedFileURL == Self.folder.standardizedFileURL
    }

    func save() throws {
        guard Self.validExtension(fileExtension) ||
                (hasLegacyCompanionName && FileManager.default.fileExists(atPath: metadata.path)) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try JSONEncoder().encode(self).write(to: metadata, options: [.atomic, .completeFileProtection])
    }

    static func load(onUnreadable: () -> Void = {}) throws -> [Entry] {
        var directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try directory.setResourceValues(options)
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> Entry? in
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      let data = try? Data(contentsOf: url),
                      var entry = try? JSONDecoder().decode(Entry.self, from: data),
                      validExtension(entry.fileExtension) || entry.hasLegacyCompanionName,
                      entry.metadata.lastPathComponent == url.lastPathComponent
                else {
                    onUnreadable()
                    return nil
                }
                if let timed = entry.cues, !valid(timed) || join(timed) != entry.transcript {
                    // Corrupt optional timings need not hide a readable transcript.
                    entry.cues = nil
                    entry.beforeClean = nil
                }
                if let labels = entry.speakers {
                    let starts = Set((entry.cues ?? []).map(\.start))
                    let names = labels.filter { starts.contains($0.key) }.compactMapValues(speakerName)
                    entry.speakers = names.isEmpty ? nil : names
                }
                if let original = entry.beforeClean {
                    if let timed = original.cues {
                        if !valid(timed) || join(timed) != original.text ||
                            timed.map(\.start) != entry.cues?.map(\.start) || timed.map(\.end) != entry.cues?.map(\.end) {
                            entry.beforeClean = nil
                        }
                    } else if entry.cues != nil || original.text.isEmpty {
                        entry.beforeClean = nil
                    }
                }
                if let duration = entry.duration, duration <= 0 || duration > 100_000 * 3600 { entry.duration = nil }
                if let marks = entry.marks {
                    let limit = entry.duration ?? 100_000 * 3600
                    entry.marks = Array(Set(marks.filter { $0 >= 0 && $0 <= limit })).sorted()
                }
                return entry
            }
            .sorted { $0.created > $1.created }
    }
}

// Optional additions are independent. Damaged timing or undo data must never
// make the original six 1.1 fields disappear from the notebook.
extension Entry {
    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        id = try data.decode(UUID.self, forKey: .id)
        created = try data.decode(Date.self, forKey: .created)
        title = try data.decode(String.self, forKey: .title)
        transcript = try data.decode(String.self, forKey: .transcript)
        notes = try data.decode(String.self, forKey: .notes)
        fileExtension = try data.decode(String.self, forKey: .fileExtension)
        duration = try? data.decode(Double.self, forKey: .duration)
        cues = try? data.decode([SpeechCue].self, forKey: .cues)
        speakers = try? data.decode([Double: String].self, forKey: .speakers)
        beforeClean = try? data.decode(TranscriptVersion.self, forKey: .beforeClean)
        bookmarked = try? data.decode(Bool.self, forKey: .bookmarked)
        marks = try? data.decode([Double].self, forKey: .marks)
        recordingSession = try? data.decode(UUID.self, forKey: .recordingSession)
        reservationTitle = try? data.decode(String.self, forKey: .reservationTitle)
        if transcript.isEmpty {
            pendingTranscription = try? data.decode(Bool.self, forKey: .pendingTranscription)
        }
    }
}
