import AppKit
import AVFoundation
import Speech

enum Permissions {

    /// Prompts for Speech Recognition authorization if it hasn't been decided.
    /// Required to use `SFSpeechRecognizer`.
    static func requestSpeechIfNeeded() {
        let status = SFSpeechRecognizer.authorizationStatus()
        switch status {
        case .notDetermined:
            print("[Vani] Requesting speech recognition access (needed to transcribe audio)…")
            SFSpeechRecognizer.requestAuthorization { s in
                print("[Vani] Speech recognition \(describe(s)).")
            }
        case .denied, .restricted:
            print("[Vani] Speech recognition access denied. Enable in System Settings → Privacy & Security → Speech Recognition.")
        case .authorized:
            print("[Vani] Speech recognition access granted.")
        @unknown default:
            break
        }
    }

    private static func describe(_ status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch status {
        case .authorized:     return "granted"
        case .denied:         return "denied"
        case .restricted:     return "restricted"
        case .notDetermined:  return "notDetermined"
        @unknown default:     return "unknown"
        }
    }

    /// Prompts for the microphone permission if it hasn't been decided yet.
    /// Required to call `AVAudioEngine.start()` with an input node.
    static func requestMicrophoneIfNeeded() {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .notDetermined:
            print("[Vani] Requesting microphone access (needed to record dictation audio)…")
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                print("[Vani] Microphone access \(granted ? "granted" : "denied")")
            }
        case .denied, .restricted:
            print("[Vani] Microphone access is denied. Enable it in System Settings → Privacy & Security → Microphone.")
        case .authorized:
            print("[Vani] Microphone access granted.")
        @unknown default:
            break
        }
    }

    /// Accessibility access is required for:
    ///   - Observing global key events (hold-Control hotkey).
    ///   - Synthesizing the ⌘V that pastes transcribed text into other apps.
    ///
    /// If it's missing, typing will silently fail. We surface it with a
    /// dialog on launch and offer to jump straight to the correct settings pane.
    @discardableResult
    static func ensureAccessibility() -> Bool {
        let trusted = AXIsProcessTrusted()
        if trusted {
            print("[Vani] Accessibility access granted.")
            return true
        }

        print("""
        [Vani] ⚠️ Accessibility permission is NOT granted.
               Needed for:
                 • Detecting the global hotkey (hold Control).
                 • Typing transcribed text into the frontmost app.
        """)

        // Fire the system prompt (adds Vani to the list in System Settings).
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(opts as CFDictionary)

        // Show a user-facing alert as well — the system prompt is easy to miss.
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Vani needs Accessibility access"
            alert.informativeText = """
            Without it, Vani cannot detect the global hotkey or paste \
            transcribed text into other apps.

            1. Click “Open Settings”.
            2. Toggle Vani on under Privacy & Security → Accessibility.
            3. Quit and relaunch Vani.
            """
            alert.addButton(withTitle: "Open Settings")
            alert.addButton(withTitle: "Later")

            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
        }

        return false
    }
}
