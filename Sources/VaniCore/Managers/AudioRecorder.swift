import AVFoundation

/// Captures mono PCM from the default input to a CAF file and publishes
/// a live input level for the HUD waveform.
///
/// ## Hard invariant: never stop on our own
///
/// Once `start()` succeeds, the recorder runs until `stop()` is
/// explicitly called from outside. Silence, pauses, voice activity,
/// clipping — none of those affect us. There is no VAD, no auto-stop,
/// no "I think the user is done" heuristic. The one and only thing
/// that ends a recording is the owner releasing the hotkey (or the
/// 5-minute safety watchdog). This guarantees that a user who says
/// "sentence one… [pause to think]… sentence two" gets every word of
/// both sentences captured into the same file.
///
/// ## Why write to a file
///
/// The previous streaming-to-recognizer architecture had to reason
/// about Apple's `SFSpeechRecognizer` auto-finalizing on silence and
/// rotating tasks, which kept losing audio across the seams. This
/// recorder sidesteps all of that: we just dump every buffer to disk
/// linearly, and the recognizer processes the whole file in one shot
/// when the user releases.
///
/// `level` (0…1) is a smoothed dB-normalised RMS of each buffer. It's
/// only for the HUD — it does not gate anything.
final class AudioRecorder: ObservableObject {

    @Published private(set) var level: Float = 0

    private let engine = AVAudioEngine()
    private var file: AVAudioFile?
    private var outputURL: URL?
    private var isRunning = false
    private var startedAt: Date?

    /// Tally of the current capture, reset in `start()`, emitted in
    /// `stop()`. Lets us prove at a glance whether every buffer made
    /// it to disk or whether writes silently failed mid-session.
    private var bufferCount = 0
    private var framesWritten: Int64 = 0
    private var writeFailures = 0

    func start() throws {
        guard !isRunning else { return }

        let input = engine.inputNode
        let hwFormat = input.outputFormat(forBus: 0)

        let url = makeOutputURL()
        outputURL = url

        // File format: 16-bit little-endian PCM mono at the hardware
        // sample rate. AVAudioFile auto-converts from the tap's native
        // Float32 buffers during write.
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: hwFormat.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]

        file = try AVAudioFile(
            forWriting: url, settings: settings,
            commonFormat: .pcmFormatFloat32, interleaved: false
        )

        bufferCount = 0
        framesWritten = 0
        writeFailures = 0

        Log.info("recording started", tag: "recorder", data: [
            "file": url.lastPathComponent,
            "hwSampleRate": hwFormat.sampleRate,
            "hwChannels": Int(hwFormat.channelCount),
            "hwCommonFormat": String(describing: hwFormat.commonFormat)
        ])

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: hwFormat) { [weak self] buffer, _ in
            guard let self else { return }
            self.bufferCount += 1
            let frames = Int64(buffer.frameLength)
            do {
                try self.file?.write(from: buffer)
                self.framesWritten += frames
            } catch {
                self.writeFailures += 1
                // Log the first failure loudly; after that we'd spam.
                if self.writeFailures == 1 {
                    Log.error("write failed", tag: "recorder", data: [
                        "bufferIdx": self.bufferCount,
                        "frames": Int(frames),
                        "error": String(describing: error)
                    ])
                }
            }
            self.updateLevel(from: buffer)
        }

        engine.prepare()
        try engine.start()
        isRunning = true
        startedAt = Date()

        DispatchQueue.main.async { self.level = 0 }
    }

    /// Stop the capture. Only called from outside — the recorder
    /// never invokes this itself. Returns the path to the finalised
    /// CAF file on success, or nil if we weren't running.
    @discardableResult
    func stop() -> URL? {
        guard isRunning else { return nil }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        file = nil
        isRunning = false
        DispatchQueue.main.async { self.level = 0 }

        let duration = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        let sizeBytes = outputURL.flatMap { try? FileManager.default
            .attributesOfItem(atPath: $0.path)[.size] as? Int } ?? 0

        // Crucial diagnostic: if `durationSec` is much larger than
        // what the framesWritten/sampleRate would suggest, we know
        // audio was captured by the mic but failed to reach the
        // file. If they match, the file really is complete and any
        // text loss is downstream in the recognizer.
        Log.info("recording stopped", tag: "recorder", data: [
            "durationSec": duration,
            "bufferCount": bufferCount,
            "framesWritten": framesWritten,
            "writeFailures": writeFailures,
            "fileSizeBytes": sizeBytes,
            "file": outputURL?.lastPathComponent ?? "nil"
        ])

        startedAt = nil
        return outputURL
    }

    // MARK: - Level metering

    private func updateLevel(from buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData?[0] else { return }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return }

        var sum: Float = 0
        for i in 0..<n {
            let s = data[i]
            sum += s * s
        }
        let rms = sqrt(sum / Float(n))

        // Map RMS → dBFS, clamp to [-50, 0] dB, then to 0…1.
        let db = 20 * log10(max(rms, 1e-7))
        let normalized = max(0, min(1, (db + 50) / 50))

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Fast attack, slow release — behaves like a VU meter.
            if normalized > self.level {
                self.level = normalized
            } else {
                self.level = self.level * 0.82 + normalized * 0.18
            }
        }
    }

    private func makeOutputURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Vani", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // UUID suffix so rapid repeat-presses can't collide on a
        // second-resolution timestamp.
        return dir.appendingPathComponent(
            "rec-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6)).caf"
        )
    }
}
