import Foundation

// Speech recognition writes "Hey Rova" in many ways: "He Rova", "Here Rova", "Hey Rover", "Herova", "Hereover",
// "Here over". Each of those counts. "However" does not, because it starts too many ordinary sentences.
enum WakePhrase {
    private static let greeting = #"(?:hey|hi|hay|hai|he|here|ok|okay|a|ஹே|ஹாய்|ஹேய்|ஏய்)"#
    private static let name = #"(?:rova|rover|roba|rowa|rovah|ரோவா|ரோவர்|ரோபா)"#
    private static let merged = #"(?:herova|heyrova|hirova|hereover|here\s+over|her\s+over|ஹேரோவா)"#
    private static let pattern = try! NSRegularExpression(
        pattern: #"^\s*(?:(?:"# + merged + "|(?:" + greeting + #"[\s,!.…]+)?"# + name
            + #")(?=$|[\s,.!?:…—-])[\s,.!?:…—-]*)+"#,
        options: [.caseInsensitive]
    )

    /// Words that steer the speech engine towards spelling the name correctly.
    static func hint(locale: String) -> String {
        locale == "ta-IN" ? "ஹே ரோவா, யூடியூப் திற. ஹே ரோவா, மணி என்ன?" : "Hey Rova, open Notes. Hey Rova, what time is it?"
    }

    static func endsSession(_ text: String) -> Bool {
        ["close", "close rova", "stop listening", "stop listening rova", "that's all", "thats all", "bye rova",
         "நிறுத்து", "மூடு"].contains(normalizedCommand(text))
    }

    static func keepsSession(_ text: String) -> Bool {
        normalizedCommand(text) == "keep listening"
    }

    /// What the speech engine tends to write for silence, music or a cough. Never treated as a request.
    static func isNoise(_ text: String) -> Bool {
        let clean = normalizedCommand(text)
        if clean.isEmpty || clean.hasPrefix("[") || clean.hasPrefix("(") || clean.hasPrefix("*") { return true }
        return ["you", "thank you", "thanks", "thank you very much", "thanks for watching", "thank you for watching",
                "bye", "okay", "ok", "oh", "uh", "um", "hmm", "so", "yeah", "the", "music", "silence"].contains(clean)
    }

    private static func normalizedCommand(_ text: String) -> String {
        text.lowercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ".,!?…")))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // nil means ordinary speech; an empty result means the caller said just the wake phrase.
    static func request(in text: String) -> String? {
        guard let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        return String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
