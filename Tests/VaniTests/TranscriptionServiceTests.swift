import XCTest
import AVFoundation
@testable import VaniCore

/// Tests the public lifecycle of `TranscriptionService` — specifically
/// that it never leaves a pending completion hanging, tolerates being
/// called out of order, and cleans up its in-flight task on cancel.
///
/// We can't exercise the on-device recognizer from a test process
/// because `SFSpeechRecognizer.authorizationStatus()` will be
/// `.notDetermined` or `.denied` in CI (the test bundle is not a
/// microphone-using app). That's actually useful: it deterministically
/// exercises the "unauthorized / unavailable" paths which historically
/// were where we leaked completions.
final class TranscriptionServiceTests: XCTestCase {

    private var scratchDir: URL!

    override func setUp() {
        super.setUp()
        scratchDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vani-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(
            at: scratchDir, withIntermediateDirectories: true
        )
    }

    override func tearDown() {
        if let scratchDir {
            try? FileManager.default.removeItem(at: scratchDir)
        }
        super.tearDown()
    }

    // MARK: - transcribe(fileURL:)

    func test_transcribe_firesCompletionWithNilIfUnauthorized() {
        let service = TranscriptionService(contextualStrings: { [] })
        let capture = makeSilentCapture(durationSec: 0.2)

        let exp = expectation(description: "completion fires")
        service.transcribe(fileURL: capture) { text in
            // In the test harness the recognizer is unauthorised, so
            // the completion must fire synchronously (or near-so) with
            // nil. That guarantee is what stops the app's HUD from
            // spinning forever if a mic permission gets revoked.
            XCTAssertNil(text)
            exp.fulfill()
        }
        wait(for: [exp], timeout: 1.0)
    }

    func test_transcribe_firesNilIfCaptureFileMissing() {
        let service = TranscriptionService(contextualStrings: { [] })
        let missing = scratchDir.appendingPathComponent("does-not-exist.caf")

        let exp = expectation(description: "completion fires")
        service.transcribe(fileURL: missing) { text in
            XCTAssertNil(text)
            exp.fulfill()
        }
        wait(for: [exp], timeout: 1.0)
    }

    func test_cancel_beforeAnythingRuns_isHarmless() {
        let service = TranscriptionService(contextualStrings: { [] })
        // Must not crash; must be safely re-entrant; must not fire
        // spurious completions.
        service.cancel()
        service.cancel()
    }

    func test_cancel_afterCompletion_doesNotRefire() {
        let service = TranscriptionService(contextualStrings: { [] })
        let capture = makeSilentCapture(durationSec: 0.2)

        var fireCount = 0
        let exp = expectation(description: "completion fires exactly once")
        service.transcribe(fileURL: capture) { _ in
            fireCount += 1
            if fireCount == 1 {
                exp.fulfill()
            }
        }
        wait(for: [exp], timeout: 1.0)

        // A cancel() after the completion already fired must not
        // re-invoke it. This is the whole "deliver-exactly-once"
        // contract the app depends on to unwind its processing UI.
        service.cancel()
        XCTAssertEqual(fireCount, 1)
    }

    func test_backToBackTranscribe_cancelsPreviousAndNeverLeaks() {
        let service = TranscriptionService(contextualStrings: { [] })
        let captureA = makeSilentCapture(durationSec: 0.2)
        let captureB = makeSilentCapture(durationSec: 0.2)

        let expB = expectation(description: "second completion fires")
        expB.assertForOverFulfill = true

        // The second call to transcribe() hard-cancels the first with
        // deliverNil: false — by design, so we don't fire a spurious nil
        // into the caller that has already moved on. The second completion
        // MUST fire; the first is intentionally dropped.
        var firstFired = false
        service.transcribe(fileURL: captureA) { _ in firstFired = true }
        service.transcribe(fileURL: captureB) { _ in expB.fulfill() }

        wait(for: [expB], timeout: 3.0)
        // The first completion must NOT have fired (hardCancel deliverNil: false).
        XCTAssertFalse(firstFired, "first completion should be silently dropped on replacement")
    }

    // MARK: - Helpers

    /// Write a tiny silent CAF file into `scratchDir` and return its URL.
    /// Lets the "file exists" branch run without touching the mic.
    private func makeSilentCapture(durationSec: Double) -> URL {
        let url = scratchDir.appendingPathComponent("\(UUID().uuidString).caf")
        let sampleRate: Double = 44_100
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let format = AVAudioFormat(
            standardFormatWithSampleRate: sampleRate, channels: 1
        )!
        let frameCount = AVAudioFrameCount(sampleRate * durationSec)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount

        do {
            let file = try AVAudioFile(
                forWriting: url, settings: settings,
                commonFormat: .pcmFormatFloat32, interleaved: false
            )
            try file.write(from: buffer)
        } catch {
            XCTFail("could not write silent capture: \(error)")
        }
        return url
    }
}
