import Foundation

/// Each timed fragment occupies a range of the displayed transcript. Keep a
/// second range for an adjacent fragment when the phrase crosses a pause.
/// No derived index is written to disk.
struct TranscriptIndex: Sendable {
    enum Source: Sendable { case transcript, notes }

    struct Hit: Equatable, Identifiable, Sendable {
        let source: Source
        let range: NSRange
        let firstTime: Double?
        var id: String { "\(source)-\(range.location)-\(range.length)" }
    }

    /// Compare whole search terms with flexible whitespace. The offsets
    /// remain in the original UTF-16 string, including line breaks, emoji,
    /// and combining marks. A notebook match is also a reachable result.
    struct Phrase: Sendable {
        let words: [String]
        init(_ query: String) { words = query.split(whereSeparator: \.isWhitespace).map(String.init) }

        func matches(_ entry: Entry, includeTitle: Bool = true) -> Bool {
            (includeTitle && first(in: entry.title) != nil)
                || first(in: entry.transcript) != nil || first(in: entry.notes) != nil
        }

        func first(in text: String) -> NSRange? {
            let value = text as NSString
            return find(in: value, starting: 0)
        }

        func find(in value: NSString, starting from: Int) -> NSRange? {
            guard let first = words.first, from >= 0 else { return nil }
            let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
            let remaining = { (pos: Int) in NSRange(location: pos, length: value.length - pos) }
            var start = from
            while start < value.length && !Task.isCancelled {
                let location = value.range(of: first, options: options, range: remaining(start), locale: .current)
                guard location.location != NSNotFound, location.length > 0 else { return nil }
                start = NSMaxRange(location)
                var cursor = start
                var complete = true
                for word in words.dropFirst() {
                    guard cursor < value.length, let firstSpace = Unicode.Scalar(value.character(at: cursor)),
                          CharacterSet.whitespacesAndNewlines.contains(firstSpace) else {
                        complete = false
                        break
                    }
                    let next = value.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted,
                                                      options: [], range: remaining(cursor)).location
                    guard next != NSNotFound else { return nil }
                    let hit = value.range(of: word, options: options.union(.anchored),
                                          range: remaining(next), locale: .current)
                    if hit.location == NSNotFound || hit.length == 0 { complete = false; break }
                    cursor = NSMaxRange(hit)
                }
                if complete {
                    let range = NSRange(location: location.location, length: cursor - location.location)
                    return value.rangeOfComposedCharacterSequences(for: range)
                }
                // "ana tree" also occurs in "banana tree". The first
                // "ana" was a partial match and overlaps the one we need.
                start = NSMaxRange(value.rangeOfComposedCharacterSequence(at: location.location))
            }
            return nil
        }
    }

    private let transcript: String
    private let notes: String
    private let spans: [Double: NSRange]
    let matches: [Hit]

    init(_ entry: Entry, matching query: String) {
        let term = Phrase(query)
        let timed = entry.cues ?? []
        transcript = entry.transcript
        notes = entry.notes
        guard !term.words.isEmpty else {
            spans = [:]
            matches = []
            return
        }

        var offsets = [Double: NSRange]()
        var ranges: [(start: Double, end: Int)] = []
        var cursor = 0
        for cue in timed where !cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let extent = NSRange(location: cursor, length: cue.text.utf16.count)
            offsets[cue.start] = extent
            ranges.append((cue.start, NSMaxRange(extent)))
            cursor = NSMaxRange(extent) + 1
        }
        var result: [Hit] = []
        var position = 0
        for source in [Source.transcript, .notes] {
            let value = (source == .notes ? entry.notes : entry.transcript) as NSString
            var start = 0
            while let found = term.find(in: value, starting: start) {
                var first: Double?
                if source == .transcript {
                    while position < ranges.count && ranges[position].end <= found.location { position += 1 }
                    if position < ranges.count { first = ranges[position].start }
                }
                result.append(Hit(source: source, range: found, firstTime: first))
                start = NSMaxRange(found)
            }
        }
        spans = offsets
        matches = result
    }

    func portion(of hit: Hit, in cue: SpeechCue) -> NSRange? {
        guard hit.source == .transcript, let extent = spans[cue.start] else { return nil }
        let part = NSIntersectionRange(hit.range, extent)
        guard part.length != 0 else { return nil }
        return NSRange(location: part.location - extent.location, length: part.length)
    }

    func excerpt(for hit: Hit, context: Int = 35) -> String {
        let string = hit.source == .notes ? notes : transcript
        guard let word = Range(hit.range, in: string) else { return "" }
        let from = string.index(word.lowerBound, offsetBy: -context, limitedBy: string.startIndex) ?? string.startIndex
        let to = string.index(word.upperBound, offsetBy: context, limitedBy: string.endIndex) ?? string.endIndex
        let snippet = string[from..<to].replacingOccurrences(of: "\n", with: " ")
        return (from == string.startIndex ? "" : "…") + snippet + (to == string.endIndex ? "" : "…")
    }

    /// Half-open intervals leave silent gaps unhighlighted.
    static func activeCue(at time: Double, in cues: [SpeechCue]) -> Double? {
        guard time.isFinite, time >= 0 else { return nil }
        var low = 0
        var high = cues.endIndex
        while low < high {
            let mid = low + (high - low) / 2
            if cues[mid].start <= time { low = mid + 1 } else { high = mid }
        }
        guard low > 0, time < cues[low - 1].end else { return nil }
        return cues[low - 1].start
    }
}
