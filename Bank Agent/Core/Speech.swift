//
//  Speech.swift
//  Bank Agent
//
//  Voice input (on-device SFSpeechRecognizer + push-to-talk recorder), TTS and
//  server-side audio playback (port of lib/speech.ts).
//

import Foundation
import AVFoundation
import Speech

enum SpeechError: LocalizedError {
    case unavailable(String)
    case denied(String)
    case timeout(String)
    case cancelled(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message), .denied(let message), .timeout(let message),
             .cancelled(let message), .failed(let message):
            return message
        }
    }
}

// MARK: - On-device speech to text

@MainActor
final class SpeechCaptureService {
    static let shared = SpeechCaptureService()

    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var timeoutTask: Task<Void, Never>?
    private var continuation: CheckedContinuation<String, Error>?
    private var lastPartial = ""
    private var partialHandler: ((String) -> Void)?

    private init() {}

    /// True when the recognizer can run without sending audio to Apple's servers.
    static var isOnDeviceAvailable: Bool {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")) else { return false }
        return recognizer.isAvailable && recognizer.supportsOnDeviceRecognition
    }

    static var isRecognizerAvailable: Bool {
        SFSpeechRecognizer(locale: Locale(identifier: "en-US"))?.isAvailable ?? false
    }

    var isListening: Bool { continuation != nil }

    func transcribe(
        requiresOnDevice: Bool,
        timeout: TimeInterval,
        onPartial: @escaping (String) -> Void
    ) async throws -> String {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else {
            throw SpeechError.unavailable("Speech recognition is not available on this device")
        }
        if requiresOnDevice && !recognizer.supportsOnDeviceRecognition {
            throw SpeechError.unavailable("On-device speech recognition is not available on this device")
        }

        let speechStatus: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard speechStatus == .authorized else {
            throw SpeechError.denied("Speech recognition permission denied")
        }

        let micGranted: Bool = await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard micGranted else {
            throw SpeechError.denied("Microphone permission denied")
        }

        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            self.lastPartial = ""
            self.partialHandler = onPartial
            self.startEngine(recognizer: recognizer, requiresOnDevice: requiresOnDevice, timeout: timeout)
        }
    }

    private func startEngine(recognizer: SFSpeechRecognizer, requiresOnDevice: Bool, timeout: TimeInterval) {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else {
                throw SpeechError.unavailable("Microphone is not available")
            }

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if requiresOnDevice { request.requiresOnDeviceRecognition = true }
            request.taskHint = .dictation

            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
                request?.append(buffer)
            }
            engine.prepare()
            try engine.start()

            self.engine = engine
            self.request = request
            self.task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor [weak self] in
                    self?.handle(result: result, error: error)
                }
            }

            timeoutTask?.cancel()
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.finish(error: SpeechError.timeout("No speech detected before the timeout"))
            }
        } catch {
            finish(error: error)
        }
    }

    private func handle(result: SFSpeechRecognitionResult?, error: Error?) {
        if let result {
            let transcript = result.bestTranscription.formattedString.trimmed
            if !transcript.isEmpty {
                if result.isFinal {
                    finish(text: transcript)
                    return
                }
                lastPartial = transcript
                partialHandler?(transcript)
            }
        }
        if let error {
            if !lastPartial.isEmpty {
                finish(text: lastPartial)
            } else {
                finish(error: SpeechError.failed(error.localizedDescription))
            }
        }
    }

    private func finish(text: String? = nil, error: Error? = nil) {
        guard let continuation else { return }
        self.continuation = nil

        timeoutTask?.cancel()
        timeoutTask = nil
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
        partialHandler = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        if let text, !text.trimmed.isEmpty {
            continuation.resume(returning: text.trimmed)
        } else {
            continuation.resume(throwing: error ?? SpeechError.failed("No speech was detected"))
        }
    }

    func cancel() {
        finish(error: SpeechError.cancelled("Cancelled"))
    }
}

// MARK: - Push-to-talk recorder (server STT fallback, POST /api/chat/voice)

@MainActor
final class AudioRecorderService {
    private var recorder: AVAudioRecorder?
    private var fileURL: URL?

    nonisolated init() {}

    var isRecording: Bool { recorder?.isRecording ?? false }

    func start() async throws {
        let granted: Bool = await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard granted else { throw SpeechError.denied("Microphone permission denied") }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        try session.setActive(true)

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice-\(Int(Date().timeIntervalSince1970)).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.prepareToRecord()
        recorder.record()
        self.recorder = recorder
        self.fileURL = url
    }

    func stop() throws -> AttachmentAsset {
        guard let recorder, let url = fileURL else {
            throw SpeechError.failed("Recording was not started")
        }
        recorder.stop()
        self.recorder = nil
        self.fileURL = nil
        let data = try Data(contentsOf: url)
        try? FileManager.default.removeItem(at: url)
        guard !data.isEmpty else { throw SpeechError.failed("No audio was recorded") }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return AttachmentAsset(data: data, name: url.lastPathComponent, mimeType: "audio/m4a")
    }

    func cancel() {
        recorder?.stop()
        recorder = nil
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        fileURL = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: - Text to speech

final class SpeechSynthesizerService: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechSynthesizerService()

    private let synthesizer = AVSpeechSynthesizer()
    private var completion: (() -> Void)?
    private(set) var isSpeaking = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    static var isTtsAvailable: Bool {
        !AVSpeechSynthesisVoice.speechVoices().isEmpty
    }

    func speak(_ text: String, completion: (() -> Void)? = nil) {
        let value = text.trimmed
        guard !value.isEmpty else {
            completion?()
            return
        }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        self.completion = completion
        isSpeaking = true
        let utterance = AVSpeechUtterance(string: value)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        isSpeaking = false
        completion = nil
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        isSpeaking = false
        let done = completion
        completion = nil
        done?()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        isSpeaking = false
        let done = completion
        completion = nil
        done?()
    }
}

// MARK: - Server-generated MP3 playback

@MainActor
final class ServerAudioPlayer {
    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var fileURL: URL?
    private(set) var isPlaying = false

    nonisolated init() {}

    func play(data: Data, completion: @escaping () -> Void) {
        stop()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("run-audio-\(UUID().uuidString).mp3")
        do {
            try data.write(to: url)
        } catch {
            completion()
            return
        }
        fileURL = url
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        self.player = player
        isPlaying = true
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.stop()
                completion()
            }
        }
        player.play()
    }

    func stop() {
        player?.pause()
        player = nil
        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
            endObserver = nil
        }
        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
            self.fileURL = nil
        }
        isPlaying = false
    }
}
