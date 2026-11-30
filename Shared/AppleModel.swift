import CoreGraphics
import Foundation
import FoundationModels
import ImageIO

/// Apple's on-device Foundation Model, built into macOS and iOS. It is not downloaded or deleted by NOVA.
enum AppleModel {
    static let id = "apple.foundation"
    static let title = "Apple on-device model"

    struct Status {
        var ready = false
        var summary = ""
        var details = ""
    }

    static func status() -> Status {
        guard #available(macOS 26, iOS 26, *) else {
            return .init(summary: "Requires macOS 26 or iOS 26 or later")
        }
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            var parts: [String] = []
            if #available(macOS 27, iOS 27, *) { parts.append("Context \(model.contextSize.formatted()) tokens") }
            parts.append(imagesSupported ? "text and image input" : "text input")
            let languages = Set(model.supportedLanguages.compactMap { $0.languageCode?.identifier })
            parts.append("\(languages.count) languages")
            if !model.supportsLocale(Locale(identifier: "ta-IN")) { parts.append("no Tamil") }
            return .init(ready: true, summary: "Built in · ready", details: parts.joined(separator: " · "))
        case .unavailable(let reason):
            let text: String
            switch reason {
            case .deviceNotEligible: text = "This device does not support Apple Intelligence"
            case .appleIntelligenceNotEnabled: text = "Apple Intelligence is turned off in Settings"
            case .modelNotReady: text = "Still downloading or preparing"
            @unknown default: text = "Unavailable"
            }
            return .init(summary: text)
        }
    }

    static var imagesSupported: Bool {
        if #available(macOS 27.2, iOS 27.2, *) { return true }
        return false
    }

    /// Runs one request and returns the full reply. Image data may be any format ImageIO can read.
    static func respond(instructions: String, prompt: String, image: Data? = nil, temperature: Double = 0.35) async throws -> String {
        guard #available(macOS 26, iOS 26, *), status().ready else {
            throw NSError(domain: "NOVA", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "The Apple on-device model is unavailable: " + status().summary])
        }
        let session = LanguageModelSession(instructions: instructions)
        let options = GenerationOptions(temperature: temperature)
        if let image, #available(macOS 27.2, iOS 27.2, *) {
            guard let source = CGImageSourceCreateWithData(image as CFData, nil),
                  let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw NSError(domain: "NOVA", code: 2, userInfo: [NSLocalizedDescriptionKey: "The image could not be read."])
            }
            return try await session.respond(options: options) { prompt; Attachment(picture) }.content
        }
        return try await session.respond(to: prompt, options: options).content
    }

    /// Streams text as new fragments. Images are answered in one piece.
    static func stream(instructions: String, prompt: String, image: Data? = nil, temperature: Double = 0.35,
                       onText: (String) -> Void) async throws {
        if image != nil {
            onText(try await respond(instructions: instructions, prompt: prompt, image: image, temperature: temperature))
            return
        }
        guard #available(macOS 26, iOS 26, *), status().ready else {
            throw NSError(domain: "NOVA", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "The Apple on-device model is unavailable: " + status().summary])
        }
        let session = LanguageModelSession(instructions: instructions)
        var sent = 0
        for try await partial in session.streamResponse(to: prompt, options: GenerationOptions(temperature: temperature)) {
            try Task.checkCancellation()
            let text = partial.content
            if text.count > sent { onText(String(text.dropFirst(sent))); sent = text.count }
        }
    }
}
