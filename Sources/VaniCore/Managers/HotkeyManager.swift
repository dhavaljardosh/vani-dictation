import AppKit

/// Push-to-talk hotkey.
///
/// Press and hold the configured modifier → start recording.
/// Release it → stop recording, transcribe, insert text.
///
/// How it works
/// ------------
/// macOS reports modifier key changes via `.flagsChanged`. We detect:
///
///   1. Target modifier transitions **alone** from not-held to held:
///      → remember the press time. Start a short hold timer (default 150ms).
///   2. If another key is pressed during the hold window, it's a combo
///      (like ⌃C). Abort — never call `onStart`.
///   3. If the modifier is still held after the timer, fire `onStart`.
///   4. When the modifier is released, fire `onStop(cancelled:)`.
///      `cancelled == true` if a combo key was pressed mid-recording; the
///      caller should discard the audio and not insert any text.
///
/// The short hold threshold prevents every brief Control press from spinning
/// up the HUD — only a deliberate hold starts recording.
///
/// Requires **Accessibility** permission for global key monitoring.
final class HotkeyManager {

    var onStart: (() -> Void)?
    var onStop: ((_ cancelled: Bool) -> Void)?

    private let settings: SettingsManager
    private var flagsMonitor: Any?
    private var keyMonitor: Any?

    // Hold state
    private var holdToken: UUID?
    private var isRecording = false
    private var isCancelled = false

    init(settings: SettingsManager) {
        self.settings = settings
        NotificationCenter.default.addObserver(
            self, selector: #selector(restart),
            name: .hotkeyChanged, object: nil
        )
    }

    deinit {
        stop()
        NotificationCenter.default.removeObserver(self)
    }

    func start() {
        stop()
        flagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlags(event)
        }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            self?.handleKeyDown(event)
        }
    }

    func stop() {
        [flagsMonitor, keyMonitor].compactMap { $0 }.forEach(NSEvent.removeMonitor)
        flagsMonitor = nil
        keyMonitor = nil
        abortHold()
    }

    @objc private func restart() {
        start()
    }

    // MARK: - Event handling

    private func handleFlags(_ event: NSEvent) {
        let flags = event.modifierFlags
        let targetHeld = flags.contains(targetMask)
        let otherHeld = !flags.intersection(nonTargetMask).isEmpty

        // Modifier just went DOWN.
        if targetHeld && holdToken == nil && !isRecording {
            if otherHeld { return } // started as a combo — ignore
            beginHold()
            return
        }

        // Modifier just went UP.
        if !targetHeld && (holdToken != nil || isRecording) {
            endHold()
        }
    }

    private func handleKeyDown(_ event: NSEvent) {
        // Any other key pressed during hold → combo, cancel.
        guard holdToken != nil || isRecording else { return }
        isCancelled = true
        if isRecording {
            endHold()
        } else {
            // Still in the pre-start window; abort so onStart never fires.
            abortHold()
        }
    }

    // MARK: - Hold lifecycle

    private func beginHold() {
        let token = UUID()
        holdToken = token
        isCancelled = false
        let delay = settings.minHoldBeforeStart

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self,
                  self.holdToken == token,
                  !self.isCancelled,
                  !self.isRecording
            else { return }
            self.isRecording = true
            self.onStart?()
        }
    }

    private func endHold() {
        let wasRecording = isRecording
        let cancelled = isCancelled
        holdToken = nil
        isRecording = false
        isCancelled = false
        if wasRecording {
            onStop?(cancelled)
        }
    }

    private func abortHold() {
        holdToken = nil
        isRecording = false
        isCancelled = false
    }

    // MARK: - Modifier mapping

    private var targetMask: NSEvent.ModifierFlags {
        switch settings.hotkey {
        case .holdControl: return .control
        case .holdOption:  return .option
        case .holdShift:   return .shift
        }
    }

    private var nonTargetMask: NSEvent.ModifierFlags {
        let all: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        return all.subtracting(targetMask)
    }
}
