import AVFoundation
import AppKit

// The audio tap only holds a short pre-roll and a bounded queue of utterances in memory.
final class SpeechBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let rate: Int
    private var preroll: [Float] = []
    private var utterance: [Float] = []
    private var silence = 0
    private var voiced = 0
    private var ready: [[Float]] = []
    // Energy of recent audio blocks. The quietest one is the room's background level, so speech is judged
    // against the room rather than a fixed level: in a room with a fan, speech still ends when you stop.
    private var recent: [Float] = []

    init(rate: Int) { self.rate = rate }

    func append(_ samples: UnsafeBufferPointer<Float>) {
        guard !samples.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard ready.count < 3 else { return }
        let energy = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)
        let background = recent.min() ?? 0
        // The first quarter second only learns the room's level.
        let warmedUp = recent.count * samples.count >= rate / 4
        let audible = warmedUp && energy > max(0.0001, background * 4)
        recent.append(energy)
        if recent.count * samples.count > rate * 3 { recent.removeFirst() }
        if utterance.isEmpty && !audible {
            preroll.append(contentsOf: samples)
            if preroll.count > rate / 4 { preroll.removeFirst(preroll.count - rate / 4) }
            return
        }
        if utterance.isEmpty {
            utterance = preroll
            preroll.removeAll(keepingCapacity: true)
        }
        utterance.append(contentsOf: samples)
        silence = audible ? 0 : silence + samples.count
        if audible { voiced += samples.count }
        if silence >= rate * 6 / 5 || utterance.count >= rate * 25 {
            if voiced >= rate / 5 { ready.append(utterance) }
            utterance.removeAll(keepingCapacity: true)
            voiced = 0
            silence = 0
        }
    }

    func take() -> [Float]? {
        lock.lock()
        defer { lock.unlock() }
        return ready.isEmpty ? nil : ready.removeFirst()
    }

    var hasSpeech: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !utterance.isEmpty || !ready.isEmpty
    }
}

@MainActor
final class WakeListener {
    private let decoder = Voice()
    private var task: Task<Void, Never>?
    private var engine: AVAudioEngine?
    private var buffer: SpeechBuffer?
    private var sampleRate: Double = 0
    private var generation = 0
    private var sessionActive = false
    private var idleSince = ContinuousClock.now
    private var idleOffered = false

    func start(available: @escaping () -> Bool, locale: @escaping () -> String,
               state: @escaping (String) -> Void, activated: @escaping () -> Void,
               request: @escaping (String) -> Void, idlePrompt: @escaping (Bool) -> Void,
               failed: @escaping (String) -> Void) {
        stop()
        let run = generation
        task = Task {
            do {
                try decoder.checkAssets()
                guard await AVCaptureDevice.requestAccess(for: .audio) else {
                    throw RovaError("Allow Rova’s microphone access in System Settings.")
                }
                try Task.checkCancellation()
                var pending: [String] = []
                while !Task.isCancelled {
                    if !available() {
                        suspendInput()
                        pending.removeAll()
                        idleSince = .now
                        state(sessionActive ? "Listening session paused" : "Wake word paused")
                    } else {
                        if engine?.isRunning != true {
                            pending.removeAll()
                            suspendInput()
                            try startInput()
                        }
                        state(sessionActive ? "Listening for your request…" : "Listening for “Hey Rova”")
                        if let source = buffer, let clip = source.take() {
                            state("Recognizing speech on this Mac…")
                            let words = try await recognize(clip, locale: locale())
                            try Task.checkCancellation()
                            if available(), buffer === source, let words {
                                let wasActive = sessionActive
                                sessionActive = true
                                if !wasActive {
                                    NSSound(named: "Tink")?.play()
                                    activated()
                                }
                                if idleOffered { idlePrompt(false) }
                                keepListening()

                                if WakePhrase.endsSession(words) {
                                    pending.removeAll()
                                    endSession()
                                } else if !words.isEmpty && !WakePhrase.keepsSession(words) {
                                    pending.append(words)
                                }
                            }
                        }

                        if sessionActive, buffer?.hasSpeech != true {
                            if !pending.isEmpty {
                                let words = pending.joined(separator: " ")
                                pending.removeAll()
                                request(words)
                            } else if !idleOffered, ContinuousClock.now - idleSince >= .seconds(120) {
                                idleOffered = true
                                idlePrompt(true)
                            }
                        }
                    }
                    try await Task.sleep(for: .milliseconds(100))
                }
            } catch is CancellationError {
                // A newer session may already own the microphone.
            } catch {
                if generation == run, !Task.isCancelled { failed(error.localizedDescription) }
            }
            if generation == run { suspendInput(); task = nil }
        }
    }

    /// The words to act on in one clip of speech, or nil when it isn't meant for Rova.
    /// The name is listened for in English, which the speech model knows best; in Tamil mode a request
    /// said with it is then read again in Tamil.
    private func recognize(_ clip: [Float], locale: String) async throws -> String? {
        if sessionActive {
            let text = try await decoder.transcribe(clip, sampleRate: sampleRate, locale: locale, wakePhraseExpected: false)
            if WakePhrase.isNoise(text) { return nil }
            return WakePhrase.request(in: text) ?? text
        }
        let english = try await decoder.transcribe(clip, sampleRate: sampleRate, locale: "en-US", wakePhraseExpected: true)
        guard let words = WakePhrase.request(in: english) else { return nil }
        guard locale == "ta-IN", !words.isEmpty else { return words }
        let tamil = try await decoder.transcribe(clip, sampleRate: sampleRate, locale: locale, wakePhraseExpected: true)
        return WakePhrase.request(in: tamil) ?? tamil
    }

    func keepListening() {
        idleSince = .now
        idleOffered = false
    }

    func endSession() {
        sessionActive = false
        keepListening()
        suspendInput()
    }

    func suspendInput() {
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        buffer = nil
    }

    func stop() {
        generation += 1
        endSession()
        task?.cancel()
        task = nil
        decoder.cancel()
    }

    private func startInput() throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard (8_000...192_000).contains(format.sampleRate), format.channelCount > 0,
              format.commonFormat == .pcmFormatFloat32, !format.isInterleaved else {
            throw RovaError("Rova could not use the current microphone format.")
        }
        let buffer = SpeechBuffer(rate: Int(format.sampleRate))
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { audio, _ in
            guard let channel = audio.floatChannelData?[0] else { return }
            buffer.append(UnsafeBufferPointer(start: channel, count: Int(audio.frameLength)))
        }
        do { try engine.start() }
        catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
        self.buffer = buffer
        sampleRate = format.sampleRate
    }
}
