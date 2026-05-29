import AppKit

public final class AppDelegate: NSObject, NSApplicationDelegate {

    private var menuBar: MenuBarController!
    private var hud: HUDWindowController!
    private var hotkeys: HotkeyManager!
    private var preferences: PreferencesWindowController!

    private let recorder = AudioRecorder()
    private let transcriber: TranscriptionService
    private let injector = TextInjector()
    private let settings = SettingsManager.shared
    private let installer = ModelInstaller()
    private let watchdog = SafetyWatchdog()
    private let rulesEngine = RulesPolishEngine()
    private let llmEngine: LLMPolishEngine

    private var isRecording = false
    private var isProcessing = false

    public override init() {
        // Bind the recognizer's vocabulary provider to live settings so the
        // freshest user dictionary is pulled on every session (no restart
        // needed when the user tweaks it).
        let settingsRef = SettingsManager.shared
        self.transcriber = TranscriptionService(
            contextualStrings: { settingsRef.effectiveVocabulary }
        )
        self.llmEngine = LLMPolishEngine(settings: settingsRef)
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        Permissions.requestMicrophoneIfNeeded()
        Permissions.requestSpeechIfNeeded()
        Permissions.ensureAccessibility()

        hud = HUDWindowController(recorder: recorder)
        preferences = PreferencesWindowController(settings: settings, installer: installer)
        menuBar = MenuBarController(
            settings: settings,
            onToggleRecording: { [weak self] in self?.toggleRecordingManually() },
            onTestPaste:       { [weak self] in self?.runTestPaste() },
            onOpenPreferences: { [weak self] in self?.preferences.show() }
        )

        configureWatchdog()

        hotkeys = HotkeyManager(settings: settings)
        hotkeys.onStart = { [weak self] in
            DispatchQueue.main.async { self?.startRecording() }
        }
        hotkeys.onStop = { [weak self] cancelled in
            DispatchQueue.main.async { self?.stopRecording(cancelled: cancelled) }
        }
        hotkeys.start()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        watchdog.disarmAll()
        hotkeys.stop()
        recorder.stop()
    }

    // MARK: - Watchdog

    private func configureWatchdog() {
        // If the user somehow holds the hotkey for five minutes straight
        // (glued, fell asleep on the key, whatever), we treat that as a
        // release and try to deliver whatever we heard.
        watchdog.onRecordingOverrun = { [weak self] in
            guard let self, self.isRecording else { return }
            self.stopRecording(cancelled: false)
        }

        // End-to-end guard. Catches genuine wedges in STT / polish / paste
        // that the per-stage timeouts somehow slip past. This is the last
        // line of defence — after this the app is back in idle no matter
        // what.
        watchdog.onProcessingOverrun = { [weak self] in
            guard let self else { return }
            self.forceResetToIdle(reason: "processing watchdog")
        }
    }

    /// Wipe all transient state and return the UI to idle. Called by the
    /// watchdog but also safe to invoke defensively from any error path.
    private func forceResetToIdle(reason: String) {
        print("[Vani] 🛟 force reset to idle (\(reason))")
        watchdog.disarmAll()
        transcriber.cancel()
        if let leftover = recorder.stop() {
            try? FileManager.default.removeItem(at: leftover)
        }
        isRecording = false
        isProcessing = false
        menuBar.setRecording(false)
        hud.hide()
    }

    // MARK: - Recording lifecycle

    private func startRecording() {
        guard !isRecording, !isProcessing else {
            Log.warn("startRecording ignored", tag: "pipeline", data: [
                "isRecording": isRecording,
                "isProcessing": isProcessing
            ])
            return
        }
        Log.info("hotkey press → start recording", tag: "pipeline")
        isRecording = true
        menuBar.setRecording(true)

        // Snapshot the frontmost app (and its icon) now — that's where the
        // transcribed text will be typed when recording ends.
        let frontApp = NSWorkspace.shared.frontmostApplication
        let icon = frontApp?.icon

        hud.showRecording(appIcon: icon)

        // Capture-then-recognize: while the hotkey is held, `AudioRecorder`
        // writes every mic buffer into a single file and publishes live
        // levels for the HUD waveform. We don't stream to the recognizer
        // at all during recording — that was the source of the
        // pause/truncation bugs. Recognition only kicks off on release,
        // against the full captured file.
        do {
            try recorder.start()
            watchdog.armRecording()
        } catch {
            print("[Vani] Failed to start recording: \(error)")
            isRecording = false
            menuBar.setRecording(false)
            hud.hide()
        }
    }

    private func stopRecording(cancelled: Bool) {
        guard isRecording else { return }
        Log.info("hotkey release → stop recording", tag: "pipeline", data: [
            "cancelled": cancelled
        ])
        isRecording = false
        menuBar.setRecording(false)
        watchdog.disarmRecording()

        let captureURL = recorder.stop()

        if cancelled {
            if let captureURL {
                try? FileManager.default.removeItem(at: captureURL)
            }
            transcriber.cancel()
            hud.hide()
            return
        }

        guard let captureURL else {
            hud.hide()
            return
        }

        isProcessing = true
        hud.showProcessing()
        watchdog.armProcessing()

        transcriber.transcribe(fileURL: captureURL) { [weak self] text in
            // The completion is already back on the main queue.
            // Clean up the scratch file regardless of outcome so we
            // don't pile up audio in /tmp.
            try? FileManager.default.removeItem(at: captureURL)
            self?.handleTranscription(text)
        }
    }

    private func handleTranscription(_ text: String?) {
        Log.info("raw transcription received", tag: "pipeline", data: [
            "chars": text?.count ?? 0,
            "isNil": text == nil,
            "preview": String((text ?? "<nil>").prefix(240))
        ])

        guard let text, !text.isEmpty else {
            watchdog.disarmProcessing()
            isProcessing = false
            hud.hide()
            return
        }

        // Pick an engine per-dictation so the user's latest toggle is
        // honoured without needing to restart the app. If the LLM engine
        // decides it can't run (model missing etc.) it falls back to
        // rules internally, so the completion is always delivered.
        let engine: PolishEngine = (
            settings.isLLMPolishEnabled && settings.isLLMModelInstalled
        ) ? llmEngine : rulesEngine

        let vocab = settings.effectiveVocabulary
        let polishStart = Date()

        // The LLM path can take real wall-clock time. Guard it with a
        // short watchdog; if it hasn't answered in `maxLLMDuration`, we
        // fall back to rules and deliver whatever we had.
        var delivered = false
        watchdog.onLLMOverrun = { [weak self] in
            guard let self, !delivered else { return }
            delivered = true
            let fallback = self.rulesEngine
            fallback.polish(text, vocabulary: vocab) { polished in
                self.finishTranscription(polished: polished,
                                         engine: "rules(fallback)",
                                         started: polishStart)
            }
        }
        watchdog.armLLM()

        engine.polish(text, vocabulary: vocab) { [weak self] polished in
            DispatchQueue.main.async {
                guard let self, !delivered else { return }
                delivered = true
                self.watchdog.disarmLLM()
                self.finishTranscription(polished: polished,
                                         engine: engine.name,
                                         started: polishStart)
            }
        }
    }

    private func finishTranscription(polished: String,
                                     engine: String,
                                     started: Date) {
        let polishMs = Date().timeIntervalSince(started) * 1000
        Log.info("polished", tag: "pipeline", data: [
            "engine": engine,
            "chars": polished.count,
            "polishMs": polishMs,
            "preview": String(polished.prefix(240))
        ])

        injector.insert(polished)
        isProcessing = false
        watchdog.disarmProcessing()
        hud.hide()
    }

    private func toggleRecordingManually() {
        if isRecording {
            stopRecording(cancelled: false)
        } else if !isProcessing {
            startRecording()
        }
    }

    /// Menu-bar "Test Paste". Waits 1s so the user can click into their
    /// target text field after closing the menu, then injects a known string.
    /// Logs loudly so it's obvious whether injection works independently of
    /// the recording pipeline.
    private func runTestPaste() {
        print("[Vani][test] will paste in 1.0s — click into a text field now")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.injector.insert("Vani test — it works.")
        }
    }
}
