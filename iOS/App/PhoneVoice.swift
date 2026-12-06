import AVFoundation
import Combine
import Speech
import UIKit
import Vision

@MainActor
final class PhoneVoice: ObservableObject {
    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var id = UUID()
    @Published private(set) var recording = false
    private var preparing = false

    func start(onText: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
        guard !recording, !preparing else { return }
        preparing = true
        let sessionID = UUID()
        id = sessionID
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard self.id == sessionID else { return }
                defer { self.preparing = false }
                guard status == .authorized, await AVAudioApplication.requestRecordPermission() else {
                    if self.id == sessionID { onError("Allow Speech Recognition and Microphone access to dictate.") }
                    return
                }
                guard self.id == sessionID else { return }
                guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
                      recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
                    onError("English on-device dictation is unavailable.")
                    return
                }
                do {
                    let audio = AVAudioSession.sharedInstance()
                    try audio.setCategory(.record, mode: .measurement)
                    try audio.setActive(true)
                    let request = SFSpeechAudioBufferRecognitionRequest()
                    request.requiresOnDeviceRecognition = true
                    request.shouldReportPartialResults = true
                    self.request = request
                    let input = self.engine.inputNode
                    let format = input.outputFormat(forBus: 0)
                    guard format.sampleRate > 0, format.channelCount > 0 else {
                        self.stop()
                        onError("No microphone input is available.")
                        return
                    }
                    input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
                    self.recording = true
                    try self.engine.start()
                    self.recognizer = recognizer
                    self.recognition = recognizer.recognitionTask(with: request) { result, error in
                        let text = result?.bestTranscription.formattedString
                        let final = result?.isFinal == true
                        let message = error?.localizedDescription
                        Task { @MainActor in
                            guard self.id == sessionID else { return }
                            if let text { onText(text) }
                            if let message { onError(message) }
                            if final || message != nil { self.stop() }
                        }
                    }
                } catch {
                    self.stop()
                    onError(error.localizedDescription)
                }
            }
        }
    }

    func stop() {
        id = UUID()
        preparing = false
        if recording {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            recording = false
        }
        if let request {
            request.endAudio()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            try? AVAudioSession.sharedInstance().setCategory(.playback)
        }
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        request = nil
    }
}


/// Listens for "Hey Rova" while the app is open, then hands the spoken request to the caller.
/// iOS does not let third-party apps listen in the background or on the Lock Screen.
@MainActor
final class PhoneWake: ObservableObject {
    static let shared = PhoneWake()
    @Published private(set) var listening = false
    @Published private(set) var heard = ""
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var session = UUID()
    private var settle: Task<Void, Never>?
    private var refresh: Task<Void, Never>?
    private var wanted = false
    private var starting = false
    private var onRequest: ((String) -> Void)?
    private var onError: ((String) -> Void)?

    // Recognition writes "Hey Rova" in several ways ("He Rova", "Hey Rover", "Herova"); each counts.
    private static let phrase = try! NSRegularExpression(
        pattern: #"(?:\b(?:hey|hi|hay|he|here|okay|ok)[\s,]+(?:rova|rover|roba|rowa)\b|\b(?:herova|heyrova|hereover)\b|^\s*(?:rova|rover|roba|rowa)\b)[\s,.!?:]*"#,
        options: [.caseInsensitive])
    /// After "Hey Rova", or after Rova answers, the next thing said is taken as a request without the name.
    private var followUntil: Date?
    private var answered = false

    private static func command(in text: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = phrase.matches(in: text, range: range).last, let end = Range(match.range, in: text) else { return nil }
        return String(text[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func start(onRequest: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
        self.onRequest = onRequest
        self.onError = onError
        wanted = true
        resume()
    }

    func stop() {
        wanted = false
        followUntil = nil
        answered = false
        teardown(deactivate: true)
    }

    /// Stops listening for a moment but keeps the audio session, so Rova can keep running in the background.
    func pause() { teardown(deactivate: false) }

    func resume() {
        guard wanted, !listening, !starting else { return }
        starting = true
        let current = UUID()
        session = current
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                defer { self.starting = false }
                guard self.session == current, self.wanted else { return }
                guard status == .authorized, await AVAudioApplication.requestRecordPermission() else {
                    self.wanted = false
                    self.onError?("Allow Speech Recognition and Microphone access to use “Hey Rova”.")
                    return
                }
                guard self.session == current else { return }
                self.begin(current)
            }
        }
    }

    private func begin(_ current: UUID) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            wanted = false
            onError?("English on-device dictation is unavailable, so “Hey Rova” cannot listen.")
            return
        }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try audio.setActive(true)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            request.contextualStrings = ["Rova", "Hey Rova"]
            self.request = request
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                teardown()
                onError?("No microphone input is available.")
                return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
            try engine.start()
            listening = true
            heard = ""
            if answered {
                answered = false
                followUntil = .now.addingTimeInterval(12)
            }
            task = recognizer.recognitionTask(with: request) { result, error in
                let text = result?.bestTranscription.formattedString
                let failed = error != nil
                Task { @MainActor in
                    guard self.session == current else { return }
                    if let text { self.handle(text, current) }
                    if failed { self.recycle() }
                }
            }
            // Speech recognition sessions are time limited, so start a fresh one regularly.
            refresh?.cancel()
            refresh = Task {
                do { try await Task.sleep(for: .seconds(45)) } catch { return }
                guard self.session == current else { return }
                self.recycle()
            }
        } catch {
            teardown()
            onError?(error.localizedDescription)
        }
    }

    private func handle(_ text: String, _ current: UUID) {
        let woke = Self.command(in: text)
        let following = followUntil.map { $0 > .now } ?? false
        guard let spoken = woke ?? (following ? text.trimmingCharacters(in: .whitespacesAndNewlines) : nil) else { return }
        if woke != nil, !following { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        // Keep the follow-up window open while the person is still talking.
        followUntil = .now.addingTimeInterval(12)
        settle?.cancel()
        heard = spoken.isEmpty ? "Listening…" : "Heard: " + spoken
        guard !spoken.isEmpty, !WakePhrase.isNoise(spoken) else { return }
        if WakePhrase.endsSession(spoken) {
            followUntil = nil
            heard = ""
            recycle()
            return
        }
        settle = Task {
            do { try await Task.sleep(for: .seconds(1.4)) } catch { return }
            guard self.session == current else { return }
            self.answered = true
            self.teardown()
            self.onRequest?(spoken)
        }
    }

    private func recycle() {
        teardown()
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            self.resume()
        }
    }

    private func teardown(deactivate: Bool = false) {
        session = UUID()
        settle?.cancel()
        refresh?.cancel()
        starting = false
        if listening {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        if deactivate {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            try? AVAudioSession.sharedInstance().setCategory(.playback)
        }
        listening = false
        heard = ""
    }
}

enum PhoneOCR {
    /// Reads English text from a photo on the device. Nothing leaves the iPhone until the user sends the message.
    static func text(from data: Data) async throws -> String {
        try await Task.detached {
            let request = VNRecognizeTextRequest()
            request.recognitionLanguages = ["en-US"]
            try VNImageRequestHandler(data: data).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }
}
