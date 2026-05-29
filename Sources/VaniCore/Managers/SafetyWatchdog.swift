import Foundation

/// Absolute, always-on safety net. Every state transition in `AppDelegate`
/// is wrapped in a deadline: if the app has been in one state too long,
/// the watchdog yanks it back to idle. This is the last line of defence
/// against a hung UI. Even if the speech recognizer, the LLM, the paste
/// engine, or anything else deadlocks, the user always gets their app
/// back within a bounded time.
///
/// There are three caps:
///   - `maxRecordingDuration` — you can't meaningfully dictate for more
///     than this in one shot. If the user forgets they're holding the
///     hotkey, we force-stop after this time, still delivering whatever
///     transcript we have.
///   - `maxProcessingDuration` — from the user releasing the hotkey
///     to delivered text. File-based on-device recognition + polish
///     + paste combined. If anything in that chain wedges, the
///     watchdog fires.
///   - `maxLLMDuration` — a tighter cap just for the LLM polish step so
///     a model-side hang can't block paste.
final class SafetyWatchdog {

    // MARK: - Configuration

    /// Once we've been recording this long, force-stop. 15 minutes
    /// is a practical ceiling: long enough for any real dictation
    /// session, short enough that a stuck key won't run forever.
    var maxRecordingDuration: TimeInterval = 15 * 60

    /// End-to-end cap on the post-release pipeline. File-based
    /// on-device recognition of a full 15-min capture can run for a
    /// minute or two on Apple Silicon and considerably longer on
    /// older Intel Macs, so we give it 5 minutes of headroom. If it
    /// still hasn't delivered after that, something is genuinely
    /// wedged and we reset.
    var maxProcessingDuration: TimeInterval = 5 * 60

    /// Just the LLM polish step. If the model stalls, we fall back to
    /// rules-based output and keep moving.
    var maxLLMDuration: TimeInterval = 5

    // MARK: - State

    private var recordingDeadline: DispatchWorkItem?
    private var processingDeadline: DispatchWorkItem?
    private var llmDeadline: DispatchWorkItem?

    // MARK: - Callbacks

    /// Fired when the recording has overrun `maxRecordingDuration`. The
    /// owner should treat this like the user releasing the hotkey.
    var onRecordingOverrun: (() -> Void)?

    /// Fired when post-release processing has overrun
    /// `maxProcessingDuration`. The owner should tear down the session
    /// and return to idle.
    var onProcessingOverrun: (() -> Void)?

    /// Fired when only the LLM step has overrun. The owner should skip
    /// the LLM output and use the fallback (rules-based) text.
    var onLLMOverrun: (() -> Void)?

    // MARK: - API

    func armRecording() {
        cancel(&recordingDeadline)
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Log.warn("recording overrun — forcing stop", tag: "watchdog", data: [
                "capSec": Int(self.maxRecordingDuration)
            ])
            self.onRecordingOverrun?()
        }
        recordingDeadline = item
        DispatchQueue.main.asyncAfter(deadline: .now() + maxRecordingDuration, execute: item)
    }

    func armProcessing() {
        cancel(&processingDeadline)
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Log.warn("processing overrun — forcing reset", tag: "watchdog", data: [
                "capSec": Int(self.maxProcessingDuration)
            ])
            self.onProcessingOverrun?()
        }
        processingDeadline = item
        DispatchQueue.main.asyncAfter(deadline: .now() + maxProcessingDuration, execute: item)
    }

    func armLLM() {
        cancel(&llmDeadline)
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Log.warn("LLM polish overrun — falling back to rules", tag: "watchdog", data: [
                "capSec": Int(self.maxLLMDuration)
            ])
            self.onLLMOverrun?()
        }
        llmDeadline = item
        DispatchQueue.main.asyncAfter(deadline: .now() + maxLLMDuration, execute: item)
    }

    func disarmRecording() { cancel(&recordingDeadline) }
    func disarmProcessing() { cancel(&processingDeadline) }
    func disarmLLM() { cancel(&llmDeadline) }

    func disarmAll() {
        disarmRecording()
        disarmProcessing()
        disarmLLM()
    }

    // MARK: - Helpers

    private func cancel(_ item: inout DispatchWorkItem?) {
        item?.cancel()
        item = nil
    }
}
