import AppKit

final class MenuBarController: NSObject {

    private let statusItem: NSStatusItem
    private let settings: SettingsManager
    private let onToggleRecording: () -> Void
    private let onTestPaste: () -> Void
    private let onOpenPreferences: () -> Void

    private var pulseTimer: Timer?
    private var pulseUp = true

    init(
        settings: SettingsManager,
        onToggleRecording: @escaping () -> Void,
        onTestPaste: @escaping () -> Void,
        onOpenPreferences: @escaping () -> Void
    ) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.settings = settings
        self.onToggleRecording = onToggleRecording
        self.onTestPaste = onTestPaste
        self.onOpenPreferences = onOpenPreferences
        super.init()
        configureButton()
        rebuildMenu()
    }

    // MARK: - State

    func setRecording(_ recording: Bool) {
        guard let button = statusItem.button else { return }
        pulseTimer?.invalidate()
        pulseTimer = nil

        if recording {
            button.image = Self.recordingImage()
            button.contentTintColor = NSColor.systemRed
            startPulse()
        } else {
            button.image = Self.idleImage()
            button.contentTintColor = nil
        }
    }

    // MARK: - Setup

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.image = Self.idleImage()
        button.imagePosition = .imageOnly
        button.toolTip = "Vani — Hold Control to dictate"
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let header = NSMenuItem(title: "Vani", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let toggle = NSMenuItem(
            title: "Start / Stop Dictation",
            action: #selector(toggleTapped), keyEquivalent: ""
        )
        toggle.target = self
        menu.addItem(toggle)

        let test = NSMenuItem(
            title: "Test Paste into Focused Field…",
            action: #selector(testPasteTapped), keyEquivalent: ""
        )
        test.target = self
        test.toolTip = "Pastes 'Vani test — it works.' into whatever is focused 1s after you click, to verify injection/permissions."
        menu.addItem(test)

        menu.addItem(.separator())

        let prefs = NSMenuItem(
            title: "Preferences…",
            action: #selector(openPreferences), keyEquivalent: ","
        )
        prefs.target = self
        menu.addItem(prefs)

        let revealLog = NSMenuItem(
            title: "Reveal Log in Finder",
            action: #selector(revealLogTapped), keyEquivalent: ""
        )
        revealLog.target = self
        revealLog.toolTip = "Opens ~/Library/Logs/Vani/vani.log so you can inspect or share it."
        menu.addItem(revealLog)

        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "Quit Vani", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q"
        )
        menu.addItem(quit)

        statusItem.menu = menu
    }

    // MARK: - Actions

    @objc private func toggleTapped() {
        onToggleRecording()
    }

    @objc private func testPasteTapped() {
        onTestPaste()
    }

    @objc private func openPreferences() {
        onOpenPreferences()
    }

    @objc private func revealLogTapped() {
        NSWorkspace.shared.activateFileViewerSelecting([Log.fileURL])
    }

    // MARK: - Pulse animation

    private func startPulse() {
        pulseTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, let button = self.statusItem.button else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.45
                button.animator().alphaValue = self.pulseUp ? 0.35 : 1.0
            }
            self.pulseUp.toggle()
        }
        RunLoop.main.add(pulseTimer!, forMode: .common)
    }

    // MARK: - Icons

    // Menu-bar glyph. `mic` is the clearest universal signal for a
    // dictation tool and stays legible at 16 pt. The recording state
    // uses the filled counterpart with a red tint + slow pulse so it's
    // instantly distinguishable without being noisy.
    private static func idleImage() -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        let img = NSImage(systemSymbolName: "mic", accessibilityDescription: "Vani")?
            .withSymbolConfiguration(cfg)
        img?.isTemplate = true
        return img
    }

    private static func recordingImage() -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        let img = NSImage(systemSymbolName: "mic.fill",
                          accessibilityDescription: "Recording")?
            .withSymbolConfiguration(cfg)
        img?.isTemplate = false
        return img
    }
}
