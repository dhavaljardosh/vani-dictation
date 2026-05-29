import XCTest
@testable import VaniCore

final class SafetyWatchdogTests: XCTestCase {

    func test_armRecording_firesAfterDuration() {
        let w = SafetyWatchdog()
        w.maxRecordingDuration = 0.1

        let fired = expectation(description: "onRecordingOverrun fired")
        w.onRecordingOverrun = { fired.fulfill() }
        w.armRecording()

        wait(for: [fired], timeout: 1.0)
    }

    func test_disarmRecording_preventsFire() {
        let w = SafetyWatchdog()
        w.maxRecordingDuration = 0.1

        var fired = false
        w.onRecordingOverrun = { fired = true }
        w.armRecording()
        w.disarmRecording()

        let done = expectation(description: "elapsed without firing")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { done.fulfill() }
        wait(for: [done], timeout: 1.0)

        XCTAssertFalse(fired)
    }

    func test_armProcessing_firesAfterDuration() {
        let w = SafetyWatchdog()
        w.maxProcessingDuration = 0.1

        let fired = expectation(description: "onProcessingOverrun fired")
        w.onProcessingOverrun = { fired.fulfill() }
        w.armProcessing()

        wait(for: [fired], timeout: 1.0)
    }

    func test_armLLM_firesAfterDuration() {
        let w = SafetyWatchdog()
        w.maxLLMDuration = 0.1

        let fired = expectation(description: "onLLMOverrun fired")
        w.onLLMOverrun = { fired.fulfill() }
        w.armLLM()

        wait(for: [fired], timeout: 1.0)
    }

    func test_disarmAll_cancelsEverything() {
        let w = SafetyWatchdog()
        w.maxRecordingDuration = 0.1
        w.maxProcessingDuration = 0.1
        w.maxLLMDuration = 0.1

        var fires = 0
        w.onRecordingOverrun = { fires += 1 }
        w.onProcessingOverrun = { fires += 1 }
        w.onLLMOverrun = { fires += 1 }

        w.armRecording()
        w.armProcessing()
        w.armLLM()
        w.disarmAll()

        let done = expectation(description: "elapsed without firing")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { done.fulfill() }
        wait(for: [done], timeout: 1.0)

        XCTAssertEqual(fires, 0)
    }

    /// Pins the recording cap so a future refactor can't silently
    /// shrink it back. The user explicitly asked for "as long as I
    /// want" with a 15-minute safety ceiling.
    func test_defaultRecordingCapIs15Minutes() {
        let w = SafetyWatchdog()
        XCTAssertEqual(w.maxRecordingDuration, 15 * 60, accuracy: 0.01)
    }

    func test_armRecordingTwice_onlyLastArmFires() {
        let w = SafetyWatchdog()
        w.maxRecordingDuration = 0.1

        var fires = 0
        w.onRecordingOverrun = { fires += 1 }
        w.armRecording()
        w.armRecording()  // should cancel the first

        let done = expectation(description: "elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { done.fulfill() }
        wait(for: [done], timeout: 1.0)

        XCTAssertEqual(fires, 1)
    }
}
