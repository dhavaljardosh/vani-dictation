import Foundation

/// Abstraction over "clean up this dictated text". Lets us swap between
/// the instant rules-based polisher and the LLM-backed one without the
/// rest of the app caring which is active.
///
/// Intentionally designed so the LLM backend can take however long it
/// takes (async) while the caller enforces a timeout — the watchdog in
/// `AppDelegate` guarantees we never wait forever.
protocol PolishEngine {
    /// Short identifier used in logs (`"rules"`, `"llm"`).
    var name: String { get }

    /// Polish raw STT text. `completion` is invoked exactly once on the
    /// main queue. If the engine fails for any reason, it MUST still
    /// invoke the completion (with the original text, or whatever it has)
    /// — silent drops are the source of hangs.
    func polish(_ raw: String, vocabulary: [String], completion: @escaping (String) -> Void)
}

/// Trivial sync wrapper around `TextPolisher` so it conforms to
/// `PolishEngine`. Runs in microseconds on the main queue.
struct RulesPolishEngine: PolishEngine {
    let name = "rules"

    func polish(_ raw: String,
                vocabulary: [String],
                completion: @escaping (String) -> Void) {
        let polisher = TextPolisher(vocabulary: vocabulary)
        completion(polisher.polish(raw))
    }
}
