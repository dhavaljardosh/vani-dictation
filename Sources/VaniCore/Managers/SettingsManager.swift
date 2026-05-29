import Foundation

enum HotkeyStyle: String, CaseIterable {
    case holdControl
    case holdOption
    case holdShift

    var displayName: String {
        switch self {
        case .holdControl: return "Hold Control"
        case .holdOption:  return "Hold Option"
        case .holdShift:   return "Hold Shift"
        }
    }
}

final class SettingsManager {

    static let shared = SettingsManager()

    private let defaults = UserDefaults.standard
    private enum Keys {
        static let hotkey = "vani.hotkey"
        static let minHoldMs = "vani.minHoldMs"
        static let vocabulary = "vani.vocabulary"
        static let llmEnabled = "vani.llm.enabled"
        static let llmModelInstalled = "vani.llm.modelInstalled"
    }

    var hotkey: HotkeyStyle {
        get {
            let raw = defaults.string(forKey: Keys.hotkey) ?? HotkeyStyle.holdControl.rawValue
            return HotkeyStyle(rawValue: raw) ?? .holdControl
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.hotkey)
            NotificationCenter.default.post(name: .hotkeyChanged, object: nil)
        }
    }

    /// Minimum time the modifier must be held before we actually start
    /// recording. Keeps accidental short taps from triggering dictation.
    var minHoldBeforeStart: TimeInterval {
        let ms = defaults.integer(forKey: Keys.minHoldMs)
        return ms > 0 ? TimeInterval(ms) / 1000.0 : 0.15
    }

    /// User-maintained list of proper nouns / domain terms that the STT
    /// pipeline should prefer. Fed directly into
    /// `SFSpeechRecognitionRequest.contextualStrings` (grounds the
    /// recognizer) and used by `TextPolisher` for canonical casing in the
    /// output. Persisted in UserDefaults as a plain string array so users
    /// can edit it by hand via `defaults write` if they want.
    var customVocabulary: [String] {
        get {
            (defaults.stringArray(forKey: Keys.vocabulary) ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        set {
            let cleaned = newValue
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            defaults.set(cleaned, forKey: Keys.vocabulary)
        }
    }

    /// User has opted in to routing polished text through the local LLM.
    /// Only honoured when `isLLMModelInstalled` is also true.
    var isLLMPolishEnabled: Bool {
        get { defaults.bool(forKey: Keys.llmEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.llmEnabled)
            NotificationCenter.default.post(name: .llmSettingsChanged, object: nil)
        }
    }

    /// Flipped to true by the model installer once the weights are on
    /// disk and verified. Flipped to false by the uninstaller.
    var isLLMModelInstalled: Bool {
        get { defaults.bool(forKey: Keys.llmModelInstalled) }
        set {
            defaults.set(newValue, forKey: Keys.llmModelInstalled)
            NotificationCenter.default.post(name: .llmSettingsChanged, object: nil)
        }
    }

    /// The effective vocabulary used by the pipeline. If the user hasn't
    /// added anything yet, we seed with the device/user full name so at
    /// least the operator's own name is pronounced correctly on day one.
    var effectiveVocabulary: [String] {
        let user = customVocabulary
        if !user.isEmpty { return user }

        var seed: [String] = []
        let fullName = NSFullUserName().trimmingCharacters(in: .whitespacesAndNewlines)
        if !fullName.isEmpty {
            seed.append(fullName)
            // Individual name tokens help the recognizer match when the
            // first and last names are spoken separately.
            let parts = fullName.split(separator: " ").map(String.init)
            if parts.count > 1 { seed.append(contentsOf: parts) }
        }
        seed.append("Vani")
        return seed
    }
}

extension Notification.Name {
    static let hotkeyChanged = Notification.Name("vani.hotkeyChanged")
    static let llmSettingsChanged = Notification.Name("vani.llmSettingsChanged")
}
