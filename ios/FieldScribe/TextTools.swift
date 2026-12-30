// From Beebo for Mac 1.1, Digital Disconnections LTD (Apache-2.0). See Offline/Licenses.
import Foundation

enum WritingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case verbatim, clean, commands, code
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct PhraseRule: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var trigger: String
    var replacement: String
    var isSnippet: Bool

    init(id: UUID = UUID(), trigger: String, replacement: String, isSnippet: Bool = false) {
        self.id = id
        self.trigger = trigger
        self.replacement = replacement
        self.isSnippet = isSnippet
    }
}

enum TextTools {
    private enum Action {
        case literal(String), punctuation(String), opening(String), join(String), line(String)
        case undo, upper, lower, filler
    }

    // Use the same token boundaries for triggers and speech. Keep identifiers,
    // contractions, links, addresses, decimals and extended graphemes intact.
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?i)(?:https?://|www\.)\S*[^\s,.!?;:]|[\w.+%-]+@[\w.-]+\.\w+|\d+(?:[.,]\d+)+|[\w-]+(?:\.[\w-]+)+|\w+(?:['’\-]\w+)*|\h+|\X"#
    )

    private static func tokens(_ text: String) -> [String] {
        let source = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: source.length))
            .map { source.substring(with: $0.range) }
    }

    // Index nodes by integer to avoid recursive teardown for long custom rules.
    private struct Lexicon {
        struct Node {
            var children = [String: Int]()
            var action: Action?
        }
        var nodes = [Node()]

        mutating func add(_ phrase: String, _ action: Action) {
            var i = 0
            for key in tokens(phrase.trimmingCharacters(in: .whitespacesAndNewlines)).map(keyForToken) {
                if let next = nodes[i].children[key] {
                    i = next
                } else {
                    nodes[i].children[key] = nodes.count
                    i = nodes.count
                    nodes.append(Node())
                }
            }
            if i != 0 { nodes[i].action = action }
        }

        func match(_ keys: [String], at start: Int) -> (Action, Int)? {
            var i = 0
            var best: (Action, Int)?
            for j in start..<keys.count {
                guard let next = nodes[i].children[keys[j]] else { break }
                i = next
                if let action = nodes[i].action { best = (action, j + 1) }
            }
            return best
        }
    }

    private static func keyForToken(_ token: String) -> String {
        if token.first?.isWhitespace == true && token.first?.isNewline == false { return " " }
        return token.lowercased()
    }

    private static func vocabulary(_ mode: WritingMode, _ language: String) -> Lexicon {
        var result = Lexicon()
        func pair(_ en: String, _ es: String, _ action: Action) {
            if language != "es" { result.add(en, action) }
            if language != "en" { result.add(es, action) }
        }
        if mode != .code {
            pair("um", "eh", .filler)
            pair("uh", "emmm", .filler)
            pair("umm", "ehhh", .filler)
            pair("uhh", "ehh", .filler)
        }
        guard mode == .commands || mode == .code else { return result }
        pair("new line", "nueva línea", .line("\n"))
        pair("new paragraph", "nuevo párrafo", .line("\n\n"))
        pair("undo last sentence", "deshacer última frase", .undo)
        pair("delete last sentence", "borrar última oración", .undo)
        pair("uppercase next", "mayúscula siguiente", .upper)
        pair("lowercase next", "minúscula siguiente", .lower)
        pair("period", "punto", .punctuation("."))
        pair("full stop", "punto final", .punctuation("."))
        pair("comma", "coma", .punctuation(","))
        pair("colon", "dos puntos", .punctuation(":"))
        pair("semicolon", "punto y coma", .punctuation(";"))
        pair("question mark", "signo de interrogación", .punctuation("?"))
        pair("exclamation mark", "signo de exclamación", .punctuation("!"))
        pair("exclamation point", "cerrar exclamación", .punctuation("!"))
        pair("close question mark", "cerrar interrogación", .punctuation("?"))
        pair("open question mark", "abrir interrogación", .opening("¿"))
        pair("open exclamation mark", "abrir exclamación", .opening("¡"))
        pair("open quote", "abrir comillas", .opening(mode == .code ? "\"" : "“"))
        pair("close quote", "cerrar comillas", .punctuation(mode == .code ? "\"" : "”"))
        pair("open paren", "abrir paréntesis", mode == .code ? .join("(") : .opening("("))
        pair("close paren", "cerrar paréntesis", .punctuation(")"))
        if mode == .code {
            pair("dot", "punto", .join("."))
            pair("underscore", "guion bajo", .join("_"))
            pair("hyphen", "guion", .join("-"))
            pair("slash", "barra", .join("/"))
            pair("backslash", "barra invertida", .join("\\"))
            pair("at sign", "arroba", .join("@"))
            pair("open bracket", "abrir corchete", .join("["))
            pair("close bracket", "cerrar corchete", .punctuation("]"))
            pair("open brace", "abrir llave", .opening("{"))
            pair("close brace", "cerrar llave", .punctuation("}"))
            pair("equals", "igual", .literal("="))
            pair("plus", "más", .literal("+"))
        }
        return result
    }

    private static let languages = ["auto", "en", "es"]
    private static let builtins = languages.map { language in
        Dictionary(uniqueKeysWithValues: WritingMode.allCases.map { ($0, vocabulary($0, language)) })
    }

    // A correction must name two members of the same closed set and include
    // an explicit correction phrase. Leave quotations and user rules literal.
    private static let weekdays: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"
    ]
    private static let dias: Set<String> = [
        "lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"
    ]

    private static func correction(in keys: [String], from start: Int, language: String) -> Int? {
        let english = language != "es" && weekdays.contains(keys[start])
        guard english || (language != "en" && dias.contains(keys[start])) else { return nil }
        var index = start + 1
        func take(_ value: String) -> Bool {
            guard index < keys.count, keys[index] == value else { return false }
            index += 1
            return true
        }
        func gap() {
            _ = take(" ")
            _ = take(",") || take(".") || take("—") || take("–") || take("-")
            _ = take(" ")
        }
        gap()
        if english {
            guard take("no") || take("sorry") else { return nil }
            gap()
            guard take("i"), take(" "), take("mean") else { return nil }
        } else {
            // “No quiero decir” without a pause can be a literal negation.
            guard (take("no") && take(",")) || take("perdón") else { return nil }
            gap()
            guard take("quiero"), take(" "), take("decir") else { return nil }
        }
        gap()
        if !english, take("el") {
            guard start >= 2, keys[start - 2] == "el", take(" ") else { return nil }
        }
        let allowed = english ? weekdays : dias
        guard index < keys.count, allowed.contains(keys[index]), keys[index] != keys[start] else { return nil }
        return index
    }

    // Only change a standalone day or a day with a short, explicit lead-in.
    // A blacklist of negatives misses names, titles, line breaks and qualifiers.
    private static let schedulingPhrases: Set<String> = [
        "ship", "ship it", "please ship", "please ship it", "we ship", "we'll ship", "we’ll ship",
        "send", "send it", "please send", "please send it", "send that", "send this", "send the email",
        "try", "try it", "i meant", "i mean", "make it", "let's do", "let’s do", "let's meet",
        "let’s meet", "we meet", "meet", "meet me", "we'll meet", "we’ll meet", "see you",
        "book it", "schedule it", "move it", "move the meeting", "the meeting is", "it's due", "it’s due",
        "la reunión es", "nos vemos", "quedamos", "envíalo", "mándalo", "lo enviamos", "quise decir"
    ]

    private static func clearLeadIn(_ keys: [String], before day: Int) -> Bool {
        // Keep the look-back bounded even on an unpunctuated hour-long draft.
        var start = day
        while start > 0 && day - start <= 16 {
            let previous = keys[start - 1]
            if previous == "." || previous == "!" || previous == "?" { break }
            start -= 1
        }
        guard day - start <= 16 else { return false }
        let prefix = keys[start..<day].filter { $0 != " " }
        let spanish = dias.contains(keys[day])
        // A bare day must start the utterance. “Dr. Friday” and “e.g. Friday”
        // have a period before the day, but neither begins a new date request.
        // Test this before removing a preposition. “To Friday” can be a name.
        if prefix.isEmpty || (spanish && prefix == ["el"]) { return start == 0 }

        var phrase = Array(prefix)
        let links = spanish ? ["el", "para"] : ["on", "by", "for", "to"]
        if let last = phrase.last, links.contains(last) {
            phrase.removeLast()
            if last == "el", phrase.last == "para" { phrase.removeLast() }
        }
        return schedulingPhrases.contains(phrase.joined(separator: " "))
    }

    private static func joinedDay(_ keys: [String], after day: Int) -> Int? {
        let english = weekdays.contains(keys[day])
        var next = day + 4
        guard next < keys.count, keys[day + 1] == " ",
              keys[day + 2] == (english ? "and" : "y"), keys[day + 3] == " " else { return nil }
        if !english, keys[next] == "el" {
            guard next + 2 < keys.count, keys[next + 1] == " " else { return nil }
            next += 2
        }
        return (english ? weekdays : dias).contains(keys[next]) ? next : nil
    }

    private static func repairs(_ keys: [String], language: String, words: Lexicon) -> [Int: Int] {
        var candidates: [(Int, Int)] = []
        var continuation: Int?
        var joined: Int?
        for i in keys.indices {
            guard let next = correction(in: keys, from: i, language: language),
                  i == continuation || i == joined || clearLeadIn(keys, before: i),
                  !(i...next).contains(where: { words.match(keys, at: $0) != nil }) else { continue }
            candidates.append((i, next))
            continuation = next
            joined = joinedDay(keys, after: next)
        }
        // A question, an alternative or a name at the end invalidates the chain.
        var accepted = [Int: Int]()
        for (i, next) in candidates.reversed() {
            if accepted[next] != nil || endsRepair(keys, at: next, accepted: accepted) {
                accepted[i] = next
            }
        }
        return accepted
    }

    private static func endsRepair(_ keys: [String], at day: Int, accepted: [Int: Int]) -> Bool {
        let english = weekdays.contains(keys[day])
        var i = day + 1
        func take(_ key: String) -> Bool {
            guard i < keys.count, keys[i] == key else { return false }
            i += 1
            return true
        }
        // A time may follow the corrected day, but another possible time or
        // any other qualifier leaves the original sentence available for review.
        if let next = joinedDay(keys, after: day) { return accepted[next] != nil }
        if take(" ") {
            if english ? take("at") : take("a") {
                guard take(" ") else { return false }
                if !english {
                    guard take("las") || take("la"), take(" ") else { return false }
                }
                guard i < keys.count, keys[i].count <= 2, keys[i].allSatisfy(\.isNumber),
                      let hour = Int(keys[i]), (0...23).contains(hour) else { return false }
                i += 1
                if take(":") {
                    guard i < keys.count, keys[i].count == 2, keys[i].allSatisfy(\.isNumber),
                          let minute = Int(keys[i]), (0...59).contains(minute) else { return false }
                    i += 1
                }
                _ = take(" ")
                if english && (take("am") || take("pm")) {
                    guard (1...12).contains(hour) else { return false }
                    _ = take(" ")
                }
            }
        }
        guard i < keys.count else { return true }
        guard take(".") || take("!") else { return false }
        _ = take(" ")
        guard i < keys.count else { return true }
        return ![".", "?", "…", "or", "maybe", "perhaps", "no", "sorry",
                 "o", "quizá", "quizás", "tal", "perdón"].contains(keys[i])
    }


    static func render(_ text: String, mode: WritingMode, language: String, rules: [PhraseRule]) -> String {
        let lang = language.lowercased().prefix { $0 != "-" && $0 != "_" }
        guard mode != .verbatim, let index = languages.firstIndex(of: String(lang)),
              var words = builtins[index][mode] else { return text }
        for rule in rules.reversed() { words.add(rule.trigger, .literal(rule.replacement)) }
        let input = tokens(text)
        let keys = input.map(keyForToken)
        let replacements = mode == .clean ? repairs(keys, language: String(lang), words: words) : [:]
        var output = Output(code: mode == .code)
        var quote: String?
        var i = 0
        while i < input.count {
            let token = input[i]
            if mode == .clean {
                if token == quote {
                    quote = nil
                } else if quote == nil {
                    switch token {
                    case "“": quote = "”"
                    case "‘": quote = "’"
                    case "«": quote = "»"
                    case "\"", "'", "\u{60}": quote = token
                    default: break
                    }
                    if let replacement = replacements[i] {
                        i = replacement
                        continue
                    }
                }
            }
            if let (action, end) = words.match(keys, at: i) {
                i = end
                switch action {
                case .literal(let value): output.append(value)
                case .opening(let value): output.append(value, tightAfter: true)
                case .join(let value): output.append(value, tightBefore: true, tightAfter: true)
                case .punctuation(let value):
                    output.mark(value)
                    if i < input.count && (input[i] == value || input[i] == ".") { i += 1 }
                case .line(let value):
                    output.line(value)
                    if i < input.count && [".", ","].contains(input[i]) { i += 1 }
                case .undo:
                    output.undo()
                    if i < input.count && [".", ",", "!", "?"].contains(input[i]) { i += 1 }
                case .upper: output.upper = true
                case .lower: output.upper = false
                case .filler:
                    let next = i < keys.count ? keys[i] : ""
                    if token == token.uppercased() || next == "?" || next == "!" {
                        output.word(token)
                    } else if next == "," || (next == "." && output.capitalize) {
                        i += 1
                    }
                }
            } else {
                i += 1
                if keys[i - 1] == " " { output.space = true }
                else if token.first?.isNewline == true {
                    // A wrapped line within a sentence keeps its original case.
                    output.line(token, startSentence: mode != .clean || output.capitalize)
                }
                else if [".", "!", "?", ";", ",", ":", ")", "”", "]", "}"].contains(token) {
                    output.mark(token)
                } else if ["¿", "¡", "“", "(", "["].contains(token) {
                    output.append(token, tightAfter: true)
                } else { output.word(token) }
            }
        }
        return output.parts.joined()
    }

    private struct Output {
        let code: Bool
        var parts = [String]()
        var starts = [Int]()
        var pendingLineStart: Int?
        var finished = false
        var capitalize = true
        var space = false
        var tight = false
        var upper: Bool?

        mutating func append(_ value: String, tightBefore: Bool = false, tightAfter: Bool = false) {
            guard !value.isEmpty else { return }
            if starts.isEmpty || finished {
                starts.append(pendingLineStart ?? parts.count)
                pendingLineStart = nil
                finished = false
            }
            if space && !tight && !tightBefore && !parts.isEmpty { parts.append(" ") }
            parts.append(value)
            space = false
            tight = tightAfter
            if !tightAfter { capitalize = false }
        }

        mutating func word(_ token: String) {
            var value = token
            if let first = token.first, first.isLetter && !token.contains("@") && !token.contains("://") && !token.contains(".") {
                if let upper {
                    value = upper ? token.uppercased() : token.lowercased()
                    self.upper = nil
                } else if !code && capitalize && token == token.lowercased() && !token.contains("_") {
                    value = first.uppercased() + token.dropFirst()
                }
            }
            append(value)
        }

        mutating func mark(_ value: String) {
            parts.append(value)
            space = false
            tight = false
            if [".", "!", "?"].contains(value) { finished = true; capitalize = true }
        }

        mutating func line(_ value: String, startSentence: Bool = true) {
            if pendingLineStart == nil { pendingLineStart = parts.count }
            parts.append(value)
            space = false
            tight = true
            finished = true
            capitalize = startSentence
        }

        mutating func undo() {
            guard let start = starts.popLast() else { return }
            parts.removeSubrange(start...)
            pendingLineStart = nil
            finished = true
            capitalize = true
            upper = nil
            tight = parts.last?.last?.isNewline == true
        }
    }
}
