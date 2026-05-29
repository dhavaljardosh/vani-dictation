import Foundation

/// Fast, local, rules-based cleanup applied to raw speech transcriptions
/// before they get pasted into the focused text field.
///
/// Design constraints:
///   - **Zero network, zero models, zero dependencies.** The whole pipeline
///     runs in well under a millisecond even on a base-M1 Mac.
///   - **Never change meaning.** Every rule is conservative: we fix
///     whitespace, capitalisation, and known proper nouns. We don't
///     paraphrase, reorder, or "summarise" — those are job for a real LLM
///     and a whole different latency budget.
///   - **Canonicalise vocabulary.** If the user has told us "Dhaval
///     Jardosh" is a proper noun, make sure that spelling/casing wins over
///     whatever Apple's recognizer guessed. `contextualStrings` already
///     boosts it inside the recognizer — this is the belt to that
///     suspenders.
///
/// Thread-safe (immutable struct).
struct TextPolisher {

    let vocabulary: [String]

    /// Polish raw STT text. Returns a cleaned string suitable for pasting.
    /// Never returns nil — an empty input yields an empty string.
    func polish(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }

        var text = raw

        text = collapseWhitespace(text)
        text = canonicaliseVocabulary(text)
        text = fixStandaloneI(text)
        text = capitaliseSentenceStarts(text)
        text = tidyPunctuationSpacing(text)
        text = enforceSpaceAfterPunctuation(text)

        return text
    }

    // MARK: - Rules

    /// Collapse runs of whitespace to a single space and trim the ends.
    /// Does not touch newlines, in case the recognizer has given us any
    /// (rare, but possible).
    private func collapseWhitespace(_ s: String) -> String {
        let pattern = "[ \\t]+"
        let collapsed = s.replacingOccurrences(
            of: pattern,
            with: " ",
            options: .regularExpression
        )
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Replace phonetic / miscased occurrences of known proper nouns with
    /// their canonical form from `vocabulary`.
    ///
    /// Strategy: we scan the text word by word and also consider N-gram
    /// windows up to the longest vocabulary phrase. A case-insensitive
    /// exact match wins; otherwise, for multi-character tokens we allow a
    /// small Damerau-style edit distance so "duval" still maps to "Dhaval".
    private func canonicaliseVocabulary(_ s: String) -> String {
        guard !vocabulary.isEmpty else { return s }

        // Pre-split vocabulary into token arrays once.
        let vocabTokens: [(canonical: String, tokens: [String])] = vocabulary.map {
            ($0, $0.split(separator: " ").map(String.init))
        }
        let maxWindow = vocabTokens.map { $0.tokens.count }.max() ?? 1

        // Split the text into words plus their trailing punctuation. We
        // keep punctuation attached so we can paste it back intact.
        let scanner = TokenScanner(text: s)
        var outputTokens: [String] = []

        var i = 0
        while i < scanner.tokens.count {
            var matched = false
            // Try largest window first so "Dhaval Jardosh" wins over
            // matching just "Dhaval".
            let upper = min(maxWindow, scanner.tokens.count - i)
            for windowSize in stride(from: upper, through: 1, by: -1) {
                let window = Array(scanner.tokens[i..<(i + windowSize)])
                let windowWords = window.map { $0.word }

                if let replacement = matchVocabulary(
                    windowWords: windowWords,
                    vocab: vocabTokens
                ) {
                    // Take the trailing punctuation of the LAST token in
                    // the window — that's what belongs to the merged term.
                    let trailingPunct = window.last?.trailingPunctuation ?? ""
                    let leadingPunct = window.first?.leadingPunctuation ?? ""
                    outputTokens.append(leadingPunct + replacement + trailingPunct)
                    i += windowSize
                    matched = true
                    break
                }
            }
            if !matched {
                outputTokens.append(scanner.tokens[i].original)
                i += 1
            }
        }

        return outputTokens.joined(separator: " ")
    }

    /// "i am" → "I am". Word-boundary regex. Very conservative — we only
    /// touch standalone lowercase `i`, never other occurrences.
    private func fixStandaloneI(_ s: String) -> String {
        let pattern = #"\bi\b"#
        return s.replacingOccurrences(
            of: pattern,
            with: "I",
            options: .regularExpression
        )
    }

    /// Capitalise the first character of the string and the first
    /// character after every sentence-ending punctuation mark.
    private func capitaliseSentenceStarts(_ s: String) -> String {
        guard !s.isEmpty else { return s }
        var chars = Array(s)
        var capitaliseNext = true
        for idx in chars.indices {
            let c = chars[idx]
            if capitaliseNext, c.isLetter {
                chars[idx] = Character(c.uppercased())
                capitaliseNext = false
            } else if ".!?".contains(c) {
                capitaliseNext = true
            } else if !c.isWhitespace {
                capitaliseNext = false
            }
        }
        return String(chars)
    }

    /// Remove any space that appears *before* `.`, `,`, `?`, `!`, `;`, `:`.
    /// The recognizer occasionally emits "hello , world" or "yes ." — this
    /// is a small cosmetic fix.
    private func tidyPunctuationSpacing(_ s: String) -> String {
        let pattern = #"\s+([.,!?;:])"#
        return s.replacingOccurrences(
            of: pattern,
            with: "$1",
            options: .regularExpression
        )
    }

    /// Ensure there's exactly one space after `.`, `,`, `?`, `!`, `;`, `:`
    /// when the next character is a letter or digit. Apple's recognizer,
    /// when gluing two speech bursts that were separated by a pause,
    /// sometimes produces `"foo.bar"` or `"foo?bar"` with no gap at all.
    ///
    /// Decimals and version numbers are left alone: the negative lookbehind
    /// `(?<!\d)` prevents matching when a digit precedes `.` or `,`, so
    /// `3.14` and `1,000` stay intact.
    private func enforceSpaceAfterPunctuation(_ s: String) -> String {
        let pattern = #"(?<!\d)([.,!?;:])(\s*)([A-Za-z0-9])"#
        return s.replacingOccurrences(
            of: pattern,
            with: "$1 $3",
            options: .regularExpression
        )
    }

    // MARK: - Vocabulary matching helpers

    /// Try to match a window of words against any entry in the vocabulary.
    /// Returns the canonical replacement string if one fits, else nil.
    private func matchVocabulary(
        windowWords: [String],
        vocab: [(canonical: String, tokens: [String])]
    ) -> String? {
        for entry in vocab where entry.tokens.count == windowWords.count {
            if wordsMatch(windowWords, entry.tokens) {
                return entry.canonical
            }
        }
        return nil
    }

    /// All tokens must match pairwise: case-insensitive exact OR within a
    /// small edit distance (scaled to token length).
    private func wordsMatch(_ a: [String], _ b: [String]) -> Bool {
        guard a.count == b.count else { return false }
        for (x, y) in zip(a, b) {
            if !tokenFuzzyEqual(x, y) { return false }
        }
        return true
    }

    private func tokenFuzzyEqual(_ a: String, _ b: String) -> Bool {
        let x = a.lowercased()
        let y = b.lowercased()
        if x == y { return true }
        // Fuzzy match only makes sense for tokens long enough that a
        // single-character slip-up matters — otherwise "he" would
        // misleadingly map to "be".
        let longer = max(x.count, y.count)
        guard longer >= 4 else { return false }
        // Allow ~33 % edit distance, rounded up, min 1. Loose enough
        // that "duval" → "Dhaval" (distance 2 at length 6) matches,
        // tight enough that short function words don't cross over
        // (the length-4 floor already keeps "he"/"be" out).
        let threshold = max(1, longer / 3)
        return editDistance(x, y) <= threshold
    }

    /// Classic Levenshtein. Fine for short tokens (a dozen chars).
    private func editDistance(_ a: String, _ b: String) -> Int {
        let ac = Array(a), bc = Array(b)
        if ac.isEmpty { return bc.count }
        if bc.isEmpty { return ac.count }

        var previous = Array(0...bc.count)
        var current = Array(repeating: 0, count: bc.count + 1)

        for i in 1...ac.count {
            current[0] = i
            for j in 1...bc.count {
                let cost = ac[i - 1] == bc[j - 1] ? 0 : 1
                current[j] = min(
                    previous[j] + 1,        // deletion
                    current[j - 1] + 1,     // insertion
                    previous[j - 1] + cost  // substitution
                )
            }
            swap(&previous, &current)
        }
        return previous[bc.count]
    }
}

// MARK: - Tokenizer

/// Splits raw text into `(leadingPunct, word, trailingPunct)` triples so
/// we can rewrite "words" without losing punctuation context.
private struct TokenScanner {
    struct Token {
        let leadingPunctuation: String
        let word: String
        let trailingPunctuation: String

        var original: String {
            leadingPunctuation + word + trailingPunctuation
        }
    }

    let tokens: [Token]

    init(text: String) {
        let punctuation = CharacterSet.punctuationCharacters
            .union(CharacterSet(charactersIn: "\"'`"))

        var result: [Token] = []
        for raw in text.split(separator: " ") {
            let piece = String(raw)
            var lead = ""
            var word = piece
            var trail = ""

            while let first = word.first, first.unicodeScalars.allSatisfy({ punctuation.contains($0) }) {
                lead.append(first)
                word.removeFirst()
            }
            while let last = word.last, last.unicodeScalars.allSatisfy({ punctuation.contains($0) }) {
                trail = String(last) + trail
                word.removeLast()
            }

            result.append(Token(leadingPunctuation: lead, word: word, trailingPunctuation: trail))
        }
        self.tokens = result
    }
}
