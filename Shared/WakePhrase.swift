import Foundation

enum WakePhrase {
    private static let pattern = try! NSRegularExpression(
        pattern: #"^\s*(?:(?:(?:hey|hi|ஹே|ஹாய்)[\s,!.…]+)?(?:nova|நோவா)(?=$|[\s,.!?:…—-])[\s,.!?:…—-]*)+"#,
        options: [.caseInsensitive]
    )

    static func endsSession(_ text: String) -> Bool {
        ["close", "close nova", "stop listening", "stop listening nova", "that's all",
         "நிறுத்து", "மூடு"].contains(normalizedCommand(text))
    }

    static func keepsSession(_ text: String) -> Bool {
        normalizedCommand(text) == "keep listening"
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
