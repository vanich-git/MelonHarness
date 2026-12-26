import Foundation
import AVFoundation
import Speech
import AppKit

/// Voice input via the macOS Speech framework (on-device / system recognition).
/// The transcript is delivered to `onTranscript` and can be inserted into the
/// composer. No cloud credentials are required.
@MainActor
final class SpeechInputService: NSObject, ObservableObject {
    static let shared = SpeechInputService()

    @Published private(set) var isRecording = false
    @Published private(set) var transcript = ""
    @Published private(set) var errorText: String?
    @Published private(set) var statusText = ""

    var onTranscript: ((String) -> Void)?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU"))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func toggle() {
        if isRecording { stop() } else { start() }
    }

    func start() {
        errorText = nil
        transcript = ""
        statusText = "Запрашиваю доступ к микрофону и распознаванию…"
        SFSpeechRecognizer.requestAuthorization { [weak self] speechStatus in
            DispatchQueue.main.async {
                guard let self else { return }
                guard speechStatus == .authorized else {
                    self.statusText = ""
                    self.errorText = "Нет разрешения на распознавание речи (Системные настройки → Конфиденциальность → Распознавание речи)."
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    DispatchQueue.main.async {
                        guard granted else {
                            self.statusText = ""
                            self.errorText = "Нет доступа к микрофону (Системные настройки → Конфиденциальность → Микрофон)."
                            return
                        }
                        self.beginRecording()
                    }
                }
            }
        }
    }

    private func beginRecording() {
        stop()
        guard let recognizer else {
            errorText = "Распознавание речи для русского языка недоступно на этом Mac."
            return
        }
        guard recognizer.isAvailable else {
            errorText = "Сервис распознавания речи временно недоступен."
            return
        }
        do {
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if #available(macOS 13.0, *) {
                request.addsPunctuation = true
            }
            self.request = request

            let input = audioEngine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
                request?.append(buffer)
            }
            audioEngine.prepare()
            try audioEngine.start()

            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let result {
                        let text = result.bestTranscription.formattedString
                        self.transcript = text
                        if result.isFinal {
                            self.finish(with: text)
                        }
                    }
                    if let error, self.isRecording {
                        if !self.transcript.isEmpty {
                            self.finish(with: self.transcript)
                        } else {
                            self.errorText = "Распознавание не удалось: \(error.localizedDescription)"
                            self.stop()
                        }
                    }
                }
            }
            isRecording = true
            statusText = "Запись… нажмите ещё раз, чтобы вставить текст"
        } catch {
            errorText = "Микрофон не запустился: \(error.localizedDescription)"
            stop()
        }
    }

    private func finish(with text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        stop()
        if !cleaned.isEmpty {
            statusText = "Готово"
            onTranscript?(cleaned)
        }
    }

    func stop() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        isRecording = false
        if errorText == nil { statusText = "" }
    }
}

/// Read assistant replies aloud with the system speech synthesizer
/// (DeepSeek Harness 0.3.0 Read aloud / TTS parity).
@MainActor
final class SpeechOutputService: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechOutputService()

    @Published private(set) var isSpeaking = false
    @Published private(set) var readingMessageID: UUID?

    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggle(messageID: UUID, text: String) {
        if isSpeaking && readingMessageID == messageID {
            stop()
            return
        }
        speak(text: text, messageID: messageID)
    }

    func speak(text raw: String, messageID: UUID? = nil) {
        let text = Self.plainText(raw)
        guard !text.isEmpty else { return }
        stop()
        readingMessageID = messageID
        let utterance = AVSpeechUtterance(string: Formatting.truncated(text, limit: 6000))
        utterance.voice = AVSpeechSynthesisVoice(language: "ru-RU") ?? AVSpeechSynthesisVoice(language: Locale.current.language.languageCode?.identifier ?? "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.95
        synthesizer.speak(utterance)
        isSpeaking = true
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        isSpeaking = false
        readingMessageID = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.isSpeaking = false
            self?.readingMessageID = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.isSpeaking = false
            self?.readingMessageID = nil
        }
    }

    static func plainText(_ raw: String) -> String {
        var text = raw
        text = text.replacingOccurrences(of: "```", with: " ")
        text = text.replacingOccurrences(of: "`", with: "")
        text = text.replacingOccurrences(of: "#", with: "")
        text = text.replacingOccurrences(of: "**", with: "")
        text = text.replacingOccurrences(of: "*", with: "")
        text = text.replacingOccurrences(of: "_", with: " ")
        return Formatting.cleanOneLine(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
