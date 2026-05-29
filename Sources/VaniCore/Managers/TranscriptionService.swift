import Foundation
import Speech
import AVFoundation

/// File-based speech recognition using `SFSpeechURLRecognitionRequest`.
///
/// We always have a complete CAF file on disk before transcription starts
/// (AudioRecorder seals the file on hotkey release). The URL request hands
/// that file directly to the recognizer, which processes the whole audio
/// in one shot — no streaming VAD, no context reset across pauses, no lost
/// sentences.
///
/// The previous approach used `SFSpeechAudioBufferRecognitionRequest` and
/// fed buffers from the file manually. That API is designed for real-time
/// mic streaming: its VAD makes segment-boundary decisions as buffers arrive
/// and resets context on silence, regardless of how fast you feed it. The
/// result was that anything spoken before a long pause disappeared. Switching
/// to the URL request eliminates all of that.
///
/// Contract: completion fires exactly once on the main queue.
final class TranscriptionService {

    private let recognizer: SFSpeechRecognizer?
    private let contextualStringsProvider: () -> [String]

    private var currentTask: SFSpeechRecognitionTask?
    private var currentCompletion: ((String?) -> Void)?
    private var didComplete = false

    init(localeIdentifier: String = "en-US",
         contextualStrings: @escaping () -> [String] = { [] }) {
        self.recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier))
        self.contextualStringsProvider = contextualStrings
    }

    // MARK: - Public API

    func transcribe(fileURL: URL, completion: @escaping (String?) -> Void) {
        hardCancel(deliverNil: false)

        guard let recognizer, recognizer.isAvailable,
              SFSpeechRecognizer.authorizationStatus() == .authorized else {
            Log.error("recognizer unavailable or not authorized", tag: "stt")
            completion(nil)
            return
        }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            Log.error("audio file missing", tag: "stt", data: ["path": fileURL.path])
            completion(nil)
            return
        }

        let req = SFSpeechURLRecognitionRequest(url: fileURL)
        req.shouldReportPartialResults = false
        req.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true
        } else {
            Log.warn("on-device unavailable — server recognition (60s cap)", tag: "stt")
        }
        if #available(macOS 13.0, *) {
            req.addsPunctuation = true
        }
        let ctx = contextualStringsProvider()
        if !ctx.isEmpty {
            req.contextualStrings = ctx
        }

        currentCompletion = completion
        didComplete = false
        let start = Date()

        let sizeBytes = (try? FileManager.default
            .attributesOfItem(atPath: fileURL.path))?[.size] as? Int ?? 0
        Log.info("recognition started", tag: "stt", data: [
            "file": fileURL.lastPathComponent,
            "fileSizeBytes": sizeBytes,
            "onDevice": recognizer.supportsOnDeviceRecognition
        ])

        currentTask = recognizer.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, !self.didComplete else { return }

                if let error = error as NSError? {
                    if error.domain == "kAFAssistantErrorDomain" && error.code == 216 { return }
                    Log.error("recognizer error", tag: "stt", data: [
                        "code": error.code,
                        "desc": error.localizedDescription
                    ])
                    self.deliver(nil, took: start)
                    return
                }

                guard let result, result.isFinal else { return }

                let text = result.bestTranscription.formattedString
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let segs = result.bestTranscription.segments
                Log.info("recognition finished", tag: "stt", data: [
                    "chars": text.count,
                    "segmentCount": segs.count,
                    "firstTs": segs.first?.timestamp ?? 0,
                    "lastTs": segs.last.map { $0.timestamp + $0.duration } ?? 0,
                    "preview": String(text.prefix(240))
                ])
                self.deliver(text.isEmpty ? nil : text, took: start)
            }
        }
    }

    func cancel() {
        hardCancel(deliverNil: true)
    }

    // MARK: - Internals

    private func deliver(_ text: String?, took start: Date) {
        guard !didComplete else { return }
        didComplete = true

        let ms = Date().timeIntervalSince(start) * 1000
        Log.info("delivered", tag: "stt", data: [
            "tookMs": Int(ms),
            "chars": text?.count ?? 0,
            "preview": String((text ?? "<nil>").prefix(240))
        ])

        let cb = currentCompletion
        currentCompletion = nil
        currentTask = nil
        cb?(text)
    }

    private func hardCancel(deliverNil: Bool) {
        currentTask?.cancel()
        currentTask = nil

        guard !didComplete else {
            currentCompletion = nil
            return
        }
        didComplete = true

        let cb = currentCompletion
        currentCompletion = nil
        if deliverNil { cb?(nil) }
    }
}
