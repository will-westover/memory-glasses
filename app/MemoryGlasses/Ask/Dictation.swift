import AVFoundation
import Speech

@MainActor
@Observable
final class Dictation {
    static let finalWait = 1.5

    private(set) var listening = false
    var problem: String?

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var starting = false
    private var finishing = false
    private var released = false
    private var transcript = ""
    private var waitingForFinal: CheckedContinuation<Void, Never>?

    func start(update: @escaping (String) -> Void) async {
        guard !listening, !starting, !finishing else { return }

        starting = true
        released = false
        transcript = ""
        defer { starting = false }

        guard await speechAllowed(), await AVAudioApplication.requestRecordPermission() else {
            problem = "Allow speech recognition and the microphone in Settings to talk to Memory Glasses."
            return
        }

        guard !released else { return }

        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            problem = "Speech recognition isn't available right now."
            return
        }

        LiveListener.shared.pause()

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

            engine.prepare()
            try engine.start()

            Self.tap(engine.inputNode, into: request)

            self.request = request
            listening = true

            task = Self.recognise(request, with: recognizer) { [weak self] text, final in
                Task { @MainActor in self?.heard(text, final: final, update: update) }
            }
        } catch {
            problem = error.localizedDescription
            stop()
        }
    }

    func finish() async -> String? {
        released = true

        guard listening else { return nil }

        finishing = true
        defer { finishing = false }

        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        listening = false

        await withCheckedContinuation { continuation in
            waitingForFinal = continuation

            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Self.finalWait))
                self.stopWaiting()
            }
        }

        stop()

        return transcript
    }

    func stop() {
        released = true

        if listening {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            request?.endAudio()
        }

        task?.cancel()
        request = nil
        task = nil
        listening = false
        stopWaiting()

        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.playback)

        LiveListener.shared.resume()
    }

    private func heard(_ text: String, final: Bool, update: (String) -> Void) {
        guard listening || waitingForFinal != nil else { return }

        transcript = text
        update(text)

        if final { stopWaiting() }
    }

    private func stopWaiting() {
        waitingForFinal?.resume()
        waitingForFinal = nil
    }

    nonisolated private static func tap(_ input: AVAudioInputNode, into request: SFSpeechAudioBufferRecognitionRequest) {
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }
    }

    nonisolated private static func recognise(_ request: SFSpeechAudioBufferRecognitionRequest, with recognizer: SFSpeechRecognizer,
                                              heard: @escaping @Sendable (String, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, _ in
            guard let result else { return }

            heard(result.bestTranscription.formattedString, result.isFinal)
        }
    }

    private func speechAllowed() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }
}
