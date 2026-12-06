import AVFoundation

@MainActor
final class Voice {
    private let speaker = AVSpeechSynthesizer()
    private var recorder: AVAudioRecorder?
    private var scratch: URL?
    private var transcription: Process?
    /// The speech engine ships inside Rova.app; development builds may use build/voice instead.
    private var assets: URL {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("voice"),
           FileManager.default.isExecutableFile(atPath: bundled.appendingPathComponent("whisper-cli").path) {
            return bundled
        }
        return RuntimeFiles.root.appendingPathComponent("voice")
    }

    var isSpeaking: Bool { speaker.isSpeaking }

    func checkAssets() throws {
        let binary = assets.appendingPathComponent("whisper-cli")
        let model = assets.appendingPathComponent("ggml-base-q5_1.bin")
        guard FileManager.default.isExecutableFile(atPath: binary.path),
              FileManager.default.isReadableFile(atPath: model.path) else {
            throw RovaError("Rova’s speech engine is missing from this copy of the app. Reinstall Rova from the latest DMG.")
        }
    }

    func start() async throws {
        try checkAssets()
        stopSpeaking()
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw RovaError("Allow Rova’s microphone access in System Settings.")
        }
        try Task.checkCancellation()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rova-voice-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        scratch = folder
        do {
            let recorder = try AVAudioRecorder(url: folder.appendingPathComponent("recording.wav"), settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false
            ])
            guard recorder.record(forDuration: 45) else { throw RovaError("Could not start the microphone.") }
            self.recorder = recorder
        } catch {
            cancel()
            throw error
        }
    }

    func finish(locale: String) async throws -> String {
        guard let scratch, let recorder else { throw CancellationError() }
        recorder.stop()
        self.recorder = nil
        defer { cancel() }
        let text = try await decode(audio: recorder.url, in: scratch, locale: locale)
        guard !text.isEmpty else { throw RovaError("No speech detected.") }
        return text
    }

    func transcribe(_ samples: [Float], sampleRate: Double, locale: String, wakePhraseExpected: Bool = true) async throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rova-wake-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = folder.appendingPathComponent("speech.wav")
        guard !samples.isEmpty, let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = pcm.floatChannelData?[0] else {
            throw RovaError("Could not prepare wake-word audio.")
        }
        pcm.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: $0.count) }
        // Close the WAV before passing it to Whisper, which resamples to 16 kHz.
        do {
            let file = try AVAudioFile(forWriting: audio, settings: format.settings)
            try file.write(from: pcm)
        }
        let hint = wakePhraseExpected ? WakePhrase.hint(locale: locale) : nil
        return try await decode(audio: audio, in: folder, locale: locale, hint: hint)
    }

    private func decode(audio: URL, in folder: URL, locale: String, hint: String? = nil) async throws -> String {
        let result = folder.appendingPathComponent("transcript")
        let process = Process()
        process.executableURL = assets.appendingPathComponent("whisper-cli")
        process.currentDirectoryURL = folder
        process.arguments = [
            "-m", assets.appendingPathComponent("ggml-base-q5_1.bin").path,
            "-f", audio.path, "-l", locale == "ta-IN" ? "ta" : "en",
            "-t", "\(min(4, max(2, ProcessInfo.processInfo.activeProcessorCount / 2)))", "-ng", "-nt", "-otxt", "-of", result.path, "-sns"
        ]
        if let hint { process.arguments?.append(contentsOf: ["--prompt", hint]) }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        transcription = process
        defer { if transcription === process { transcription = nil } }
        let status = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, Error>) in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() }
            catch { continuation.resume(throwing: error) }
        }
        try Task.checkCancellation()
        guard status == 0 else { throw RovaError("Local transcription failed. Try a short recording.") }
        return try String(contentsOf: result.appendingPathExtension("txt"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() {
        recorder?.stop()
        recorder = nil
        if let transcription, transcription.isRunning { transcription.terminate() }
        transcription = nil
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
        scratch = nil
    }

    func stopSpeaking() { speaker.stopSpeaking(at: .immediate) }

    func speak(_ text: String) throws {
        let tamil = text.unicodeScalars.contains { (0x0B80...0x0BFF).contains(Int($0.value)) }
        let language = tamil ? "ta" : "en"
        guard let voice = AVSpeechSynthesisVoice(language: tamil ? "ta-IN" : "en-US")
            ?? AVSpeechSynthesisVoice.speechVoices().first(where: { $0.language.hasPrefix(language + "-") }) else {
            throw RovaError("Install a \(tamil ? "Tamil" : "English") system voice in macOS Accessibility settings.")
        }
        stopSpeaking()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        speaker.speak(utterance)
    }
}
