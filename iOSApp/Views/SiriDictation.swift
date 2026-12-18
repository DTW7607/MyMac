import AVFoundation
import Observation
import Speech

/// Audio stays on the phone. Only explicit submission sends the edited text.
@Observable @MainActor
final class SiriDictation {
    private(set) var listening = false
    private(set) var authorizing = false
    private(set) var error: String?
    private var id = UUID()
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var activated = false
    private var silence: Task<Void, Never>?
    private var receivedText = false

    func start(update: @escaping @MainActor (String) -> Void) {
        stop()
        let token = id
        listening = true
        authorizing = true
        Task { [self] in
            let microphone = await AVAudioApplication.requestRecordPermission()
            guard id == token else { return }
            var authorized = microphone && SFSpeechRecognizer.authorizationStatus() == .authorized
            if microphone && !authorized {
                authorized = await withCheckedContinuation { continuation in
                    SFSpeechRecognizer.requestAuthorization { @Sendable status in continuation.resume(returning: status == .authorized) }
                }
            }
            guard id == token else { return }
            authorizing = false
            guard authorized else {
                stop()
                error = String(localized: "Allow Microphone and Speech Recognition in Settings.")
                return
            }
            guard let recognizer = SFSpeechRecognizer(locale: .current), recognizer.isAvailable,
                  recognizer.supportsOnDeviceRecognition else { unavailable(); return }
            do {
                let audio = AVAudioSession.sharedInstance()
                try audio.setCategory(.record, mode: .measurement)
                try audio.setActive(true)
                activated = true
                let engine = AVAudioEngine()
                let input = engine.inputNode
                let format = input.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else { unavailable(); return }
                let request = SFSpeechAudioBufferRecognitionRequest()
                request.requiresOnDeviceRecognition = true
                request.shouldReportPartialResults = true
                self.request = request
                self.engine = engine
                input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.capture(request))
                engine.prepare()
                try engine.start()
                finishAfterPause(.seconds(8))
                recognition = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, failure in
                    let text = result?.bestTranscription.formattedString
                    let final = result?.isFinal == true
                    let failed = failure != nil
                    Task { @MainActor in
                        guard let self, self.id == token else { return }
                        if let text, !text.isEmpty {
                            self.receivedText = true
                            update(text)
                            if self.engine != nil { self.finishAfterPause(.milliseconds(1400)) }
                        }
                        if final || failed {
                            if self.receivedText || final || self.engine == nil { self.stop() }
                            else { self.unavailable() }
                        }
                    }
                }
            } catch { unavailable() }
        }
    }

    // AVAudioEngine invokes the tap on its own realtime audio thread.
    nonisolated private static func capture(_ request: SFSpeechAudioBufferRecognitionRequest) -> AVAudioNodeTapBlock {
        { buffer, _ in request.append(buffer) }
    }

    // Finish the utterance when partial results settle. Give the recognizer
    // time to normalize numbers and punctuation before discarding its task.
    private func finishAfterPause(_ delay: Duration) {
        silence?.cancel()
        let token = id
        silence = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.id == token else { return }
            // No speech before the idle timeout is a normal cancellation.
            guard self.receivedText else { self.stop(); return }
            self.endCapture()
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            if self.id == token { self.stop() }
        }
    }

    private func endCapture() {
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        request?.endAudio()
        request = nil
        if activated { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        activated = false
    }

    func stop() {
        id = UUID()
        silence?.cancel()
        silence = nil
        endCapture()
        recognition?.cancel()
        recognition = nil
        receivedText = false
        authorizing = false
        listening = false
        error = nil
    }

    private func unavailable() {
        stop()
        error = String(localized: "On-device dictation is unavailable. Type your question instead.")
    }
}
