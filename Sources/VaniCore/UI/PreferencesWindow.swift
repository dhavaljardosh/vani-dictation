import AppKit
import SwiftUI

/// Owns the Preferences window — a single SwiftUI view rendered into a
/// regular `NSWindow`. Lazy-created on first open so launching the app
/// costs nothing if the user never cracks Preferences.
final class PreferencesWindowController: NSObject, NSWindowDelegate {

    private var window: NSWindow?
    private let settings: SettingsManager
    private let installer: ModelInstaller

    init(settings: SettingsManager, installer: ModelInstaller) {
        self.settings = settings
        self.installer = installer
        super.init()
    }

    /// Bring the Preferences window to the front, creating it on demand.
    func show() {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let view = PreferencesView(settings: settings, installer: installer)
        let hosting = NSHostingView(rootView: view)

        let size = NSSize(width: 520, height: 540)
        let w = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        w.title = "Vani Preferences"
        w.contentView = hosting
        w.center()
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.setContentSize(size)

        self.window = w

        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Keep the controller around but drop the window so memory is
        // returned when it's not visible. Next `show()` rebuilds it.
        window = nil
    }
}

// MARK: - SwiftUI view

private struct PreferencesView: View {
    let settings: SettingsManager
    @ObservedObject var installer: ModelInstaller

    @State private var selectedHotkey: HotkeyStyle
    @State private var vocabularyText: String
    @State private var advancedPolish: Bool

    init(settings: SettingsManager, installer: ModelInstaller) {
        self.settings = settings
        self.installer = installer
        _selectedHotkey = State(initialValue: settings.hotkey)
        _vocabularyText = State(initialValue: settings.customVocabulary.joined(separator: "\n"))
        _advancedPolish = State(initialValue: settings.isLLMPolishEnabled)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                hotkeySection
                vocabularySection
                llmSection
                footer
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(width: 520)
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Vani")
                .font(.system(size: 22, weight: .semibold))
            Text("System-wide dictation. Hold your hotkey, speak, release, and the text lands wherever your cursor is.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var hotkeySection: some View {
        SectionBox(title: "Hotkey") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(HotkeyStyle.allCases, id: \.self) { style in
                    RadioRow(label: style.displayName,
                             isSelected: selectedHotkey == style) {
                        selectedHotkey = style
                        settings.hotkey = style
                    }
                }
                Text("Hold the key to record, release to transcribe. Taps under 150 ms are ignored so you can still use the modifier for other shortcuts.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
    }

    private var vocabularySection: some View {
        SectionBox(title: "Vocabulary") {
            VStack(alignment: .leading, spacing: 8) {
                Text("One term per line. Names, product names, or any words the recognizer keeps misspelling. These get fed to the speech engine and used to canonicalise spelling in the output.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                TextEditor(text: $vocabularyText)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 90, maxHeight: 140)
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    )

                HStack {
                    Button("Save") {
                        let terms = vocabularyText
                            .split(whereSeparator: { $0.isNewline })
                            .map { String($0).trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                        settings.customVocabulary = terms
                    }
                    .keyboardShortcut(.defaultAction)

                    Spacer()

                    if settings.customVocabulary.isEmpty {
                        Text("Using defaults from your user name.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(settings.customVocabulary.count) term\(settings.customVocabulary.count == 1 ? "" : "s") saved")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var llmSection: some View {
        SectionBox(title: "Advanced Polish (Local LLM)") {
            VStack(alignment: .leading, spacing: 12) {
                Text("An optional local model that cleans up punctuation, disfluencies, and proper nouns. Runs entirely on your Mac — nothing is sent to a server.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                modelStatusBlock
                modelActionsRow

                Divider().padding(.vertical, 2)

                Toggle(isOn: Binding(
                    get: { advancedPolish },
                    set: { newValue in
                        advancedPolish = newValue
                        settings.isLLMPolishEnabled = newValue
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use advanced polish on new dictations")
                            .font(.system(size: 12))
                        Text(toggleHint)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .disabled(!installer.isInstalled)
            }
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            Text("Vani · v0.1 · Local-only by design")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: - LLM sub-blocks

    @ViewBuilder
    private var modelStatusBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(installer.model.displayName)
                .font(.system(size: 12, weight: .medium))
            Text("Approx. \(installer.model.approxSizeMB) MB · downloaded once, then used offline")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            statusLine
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    @ViewBuilder
    private var statusLine: some View {
        switch installer.state {
        case .notInstalled:
            Label("Not installed", systemImage: "xmark.circle")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

        case .downloading(let received, let total, let current):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    ProgressView(value: Double(received), total: Double(max(total, 1)))
                        .frame(maxWidth: .infinity)
                    Text(progressPercentString(received: received, total: total))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                Text("\(current) — \(formatBytes(received)) / ~\(formatBytes(total))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 4)

        case .installed:
            Label("Model ready — \(installer.modelDirectory.path)", systemImage: "checkmark.seal.fill")
                .font(.system(size: 11))
                .foregroundStyle(.green)
                .lineLimit(1)
                .truncationMode(.middle)

        case .failed(let msg):
            Label("Download failed — \(msg)", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.red)
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private var modelActionsRow: some View {
        HStack {
            switch installer.state {
            case .notInstalled, .failed:
                Button("Download Model") { installer.install() }
                    .buttonStyle(.borderedProminent)
            case .downloading:
                Button("Cancel Download") { installer.cancel() }
            case .installed:
                Button("Remove Model") { installer.uninstall() }
            }
            Spacer()
        }
    }

    // MARK: - Helpers

    private var toggleHint: String {
        if !installer.isInstalled {
            return "Download the model above to enable this."
        }
        return "When on, transcriptions are cleaned up with the local model. Falls back to rules-based polish automatically if anything goes wrong."
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_000_000
        if mb >= 1 {
            return String(format: "%.1f MB", mb)
        }
        let kb = Double(bytes) / 1_000
        return String(format: "%.0f KB", kb)
    }

    private func progressPercentString(received: Int64, total: Int64) -> String {
        guard total > 0 else { return "—" }
        let pct = Int(Double(received) / Double(total) * 100)
        return "\(min(pct, 100))%"
    }
}

// MARK: - Little SwiftUI building blocks

private struct SectionBox<Content: View>: View {
    let title: String
    let content: () -> Content

    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .kerning(0.4)
            content()
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.03))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
        }
    }
}

private struct RadioRow: View {
    let label: String
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(label)
                    .font(.system(size: 12))
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
