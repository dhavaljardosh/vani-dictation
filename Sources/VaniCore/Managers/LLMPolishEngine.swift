import Foundation

/// Advanced text polish backed by a local LLM.
///
/// ⚠️ The actual MLX inference path is not yet wired — intentionally,
/// because adding the MLX-Swift dependency to the package is a big,
/// irreversible compile-time commitment and we want the download UX
/// landed and verified first. When we turn MLX on, the only file that
/// changes is this one: `polish(...)` starts calling the real
/// `LLMModelFactory` pipeline, and everything upstream stays put.
///
/// Until then this engine:
///   1. Checks that the model is actually installed on disk.
///   2. Logs a clear `[llm] stub` line so we can trace it in Console.
///   3. Delegates to the instant `RulesPolishEngine` so output quality
///      is no worse than rules-only — the user sees exactly the same
///      polish they'd get with the toggle off, no regression.
///
/// When the user toggles "Use advanced polish" and the model isn't
/// installed yet (or got deleted), we fail open to rules-only so
/// they're never stuck waiting on a backend that isn't there.
final class LLMPolishEngine: PolishEngine {
    let name = "llm"

    private let settings: SettingsManager
    private let rules = RulesPolishEngine()

    init(settings: SettingsManager) {
        self.settings = settings
    }

    func polish(_ raw: String,
                vocabulary: [String],
                completion: @escaping (String) -> Void) {

        guard settings.isLLMModelInstalled else {
            print("[Vani][llm] model not installed, using rules")
            rules.polish(raw, vocabulary: vocabulary, completion: completion)
            return
        }

        // TODO(next turn): load the MLX container, prepare the prompt
        // with `vocabulary` as contextual terms, generate, and hand back
        // the cleaned output. See PolishPrompt.swift for the template.
        print("[Vani][llm] stub — model on disk but inference not yet wired; using rules")
        rules.polish(raw, vocabulary: vocabulary, completion: completion)
    }
}
