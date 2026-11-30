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

    init(rate: Int) { self.rate = rate }

    func append(_ samples: UnsafeBufferPointer<Float>) {
        guard !samples.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard ready.count < 3 else { return }
        let energy = samples.reduce(Float(0)) { $0 + $1 * $1 }
        let audible = energy / Float(samples.count) > 0.0001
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
        if silence >= rate * 2 || utterance.count >= rate * 25 {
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
                    throw NovaError("Allow NOVA’s microphone access in System Settings.")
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
                        state(sessionActive ? "Listening for your request…" : "Listening for “Hey Nova”")
                        if let source = buffer, let clip = source.take() {
                            state("Recognizing speech on this Mac…")
                            let text = try await decoder.transcribe(clip, sampleRate: sampleRate, locale: locale(),
                                                                    wakePhraseExpected: !sessionActive)
                            try Task.checkCancellation()
                            if available(), buffer === source, !text.isEmpty,
                               let words = WakePhrase.request(in: text) ?? (sessionActive ? text : nil) {
                                let wasActive = sessionActive
                                sessionActive = true
                                if !wasActive { activated() }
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
            throw NovaError("NOVA could not use the current microphone format.")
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
