import AppKit
import Carbon.HIToolbox

/// Inserts transcribed text into the frontmost app at the current cursor.
///
/// Strategy (with two fallbacks so "nothing happens" is impossible to reach silently):
///
///   1. Primary  — CGEvent-synthesized ⌘V with a `.privateState` event source
///                 so no stale modifier state from the user's own Control
///                 release can leak into the injected event.
///   2. Fallback — AppleScript `System Events` keystroke. Slower but works
///                 in edge cases where CGEvent posting is suppressed.
///
/// Both paths require **Accessibility** permission. If it's missing we log
/// loudly and give up — posting CGEvents without Accessibility silently
/// drops the events, which is the worst kind of bug.
final class TextInjector {

    /// Call this to insert text into the currently focused field.
    func insert(_ text: String) {
        guard !text.isEmpty else {
            print("[Vani][inject] empty text, skipping")
            return
        }

        let trusted = AXIsProcessTrusted()
        let target = frontmostAppName() ?? "<unknown>"
        print("[Vani][inject] request: \(text.count) chars → \(target), AX=\(trusted)")

        guard trusted else {
            print("""
            [Vani][inject] ❌ Accessibility permission is NOT granted to this build.
                            CGEvent posts would be silently dropped.
                            Fix: System Settings → Privacy & Security → Accessibility,
                                 enable Vani (or the running binary).
                                 Then quit and relaunch Vani.
            """)
            return
        }

        pasteViaClipboard(text)
    }

    // MARK: - Primary: clipboard + ⌘V

    private func pasteViaClipboard(_ text: String) {
        let pb = NSPasteboard.general
        let previousString = pb.string(forType: .string)
        let beforeCount = pb.changeCount

        pb.clearContents()
        pb.setString(text, forType: .string)

        // Let the clipboard settle and give any just-released modifier keys
        // time to propagate out of the system's key state.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            let afterCount = pb.changeCount
            let verifiedOnClipboard = (pb.string(forType: .string) == text)
            let front = self.frontmostAppName() ?? "<unknown>"
            print("[Vani][inject] clipboard: \(beforeCount)→\(afterCount), contentsMatch=\(verifiedOnClipboard), frontmost=\(front)")

            guard verifiedOnClipboard else {
                print("[Vani][inject] clipboard write failed, trying AppleScript fallback")
                self.appleScriptKeystroke(text)
                self.restoreClipboard(previousString, after: 0.5)
                return
            }

            let posted = self.postCommandV()
            if !posted {
                print("[Vani][inject] CGEvent ⌘V failed, trying AppleScript fallback")
                self.appleScriptCommandV()
            }

            self.restoreClipboard(previousString, after: 0.5)
        }
    }

    @discardableResult
    private func postCommandV() -> Bool {
        // `.privateState` creates an event source with no inherited modifier
        // state. We then explicitly set Command. This avoids any chance that
        // residual Control (from the user's hold release) bleeds into the
        // ⌘V event and turns it into ⌃⌘V.
        guard let source = CGEventSource(stateID: .privateState) else {
            print("[Vani][inject] ❌ CGEventSource(.privateState) returned nil")
            return false
        }
        let vKey = CGKeyCode(kVK_ANSI_V)

        guard
            let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true),
            let up   = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        else {
            print("[Vani][inject] ❌ CGEvent creation failed")
            return false
        }

        down.flags = .maskCommand
        up.flags = .maskCommand

        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        print("[Vani][inject] ✅ ⌘V posted via CGEvent")
        return true
    }

    private func restoreClipboard(_ previous: String?, after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            let pb = NSPasteboard.general
            pb.clearContents()
            if let previous {
                pb.setString(previous, forType: .string)
            }
        }
    }

    // MARK: - Fallback: AppleScript

    private func appleScriptCommandV() {
        runAppleScript("""
        tell application "System Events" to keystroke "v" using {command down}
        """)
    }

    /// Fallback that types character-by-character via System Events.
    private func appleScriptKeystroke(_ text: String) {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        runAppleScript("""
        tell application "System Events" to keystroke "\(escaped)"
        """)
    }

    private func runAppleScript(_ source: String) {
        var err: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            print("[Vani][inject] ❌ NSAppleScript init failed")
            return
        }
        _ = script.executeAndReturnError(&err)
        if let err {
            print("[Vani][inject] ❌ AppleScript error: \(err)")
        } else {
            print("[Vani][inject] ✅ AppleScript fallback succeeded")
        }
    }

    // MARK: - Utilities

    private func frontmostAppName() -> String? {
        NSWorkspace.shared.frontmostApplication?.localizedName
    }
}
