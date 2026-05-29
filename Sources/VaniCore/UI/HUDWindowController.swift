import AppKit
import SwiftUI

/// Compact pill shown near the bottom center of the screen while Vani is
/// recording or transcribing. Uses a non-activating `NSPanel` so it never
/// steals focus from the text field the user is typing into.
final class HUDWindowController {

    private let panel: NSPanel
    private let state = HUDState()
    private let recorder: AudioRecorder

    init(recorder: AudioRecorder) {
        self.recorder = recorder

        let content = HUDView(state: state, recorder: recorder)
        let hosting = NSHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = false

        let size = NSSize(width: 120, height: 38)

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.worksWhenModal = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = hosting
        panel.alphaValue = 0

        self.panel = panel
    }

    // MARK: - Public

    func showRecording(appIcon: NSImage?) {
        state.appIcon = appIcon
        state.phase = .recording
        present()
    }

    func showProcessing() {
        state.phase = .processing
        if !panel.isVisible { present() }
    }

    func hide() {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.panel.orderOut(nil)
        })
    }

    // MARK: - Private

    private func present() {
        positionNearBottomCenter()
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }
    }

    private func positionNearBottomCenter() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let w = panel.frame.width
        let x = visible.midX - w / 2
        let y = visible.minY + 48
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}
