import XCTest
@testable import VaniCore

final class TextPolisherTests: XCTestCase {

    // MARK: - Basics

    func test_emptyInputReturnsEmpty() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertEqual(p.polish(""), "")
    }

    func test_noOpOnAlreadyPolishedText() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertEqual(p.polish("Hello world."), "Hello world.")
    }

    // MARK: - Whitespace

    func test_collapsesRunsOfSpaces() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertEqual(p.polish("Hello    world"), "Hello world")
    }

    func test_trimsLeadingAndTrailingWhitespace() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertEqual(p.polish("   hi there   "), "Hi there")
    }

    // MARK: - Capitalisation

    func test_capitalisesFirstCharacter() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertEqual(p.polish("hello there"), "Hello there")
    }

    func test_capitalisesAfterSentenceEndings() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertEqual(p.polish("hello. how are you? fine! thanks."),
                       "Hello. How are you? Fine! Thanks.")
    }

    // MARK: - Standalone "i"

    func test_standaloneLowercaseIBecomesCapitalI() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertEqual(p.polish("i think i like it"), "I think I like it")
    }

    func test_doesNotTouchIInsideWords() {
        let p = TextPolisher(vocabulary: [])
        // "is", "it", "interesting" contain i but not as standalone.
        // "iMac" should survive (rare in dictation, but make sure we
        // don't corrupt it).
        XCTAssertEqual(p.polish("is it interesting"),
                       "Is it interesting")
    }

    // MARK: - Punctuation spacing

    func test_removesSpaceBeforePunctuation() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertEqual(p.polish("hello , world ."), "Hello, world.")
    }

    // MARK: - Vocabulary canonicalisation

    func test_vocabularyReplacesMiscasedProperNoun() {
        let p = TextPolisher(vocabulary: ["Dhaval Jardosh"])
        XCTAssertEqual(p.polish("i met dhaval jardosh today"),
                       "I met Dhaval Jardosh today")
    }

    func test_vocabularyFuzzyMatchesNearMiss() {
        // "duval" -> "Dhaval" via edit-distance match.
        let p = TextPolisher(vocabulary: ["Dhaval"])
        XCTAssertEqual(p.polish("duval is here"), "Dhaval is here")
    }

    func test_vocabularyPrefersLongestMatch() {
        // "Dhaval Jardosh" should win over just "Dhaval" + " Jardosh".
        let p = TextPolisher(vocabulary: ["Dhaval", "Jardosh", "Dhaval Jardosh"])
        XCTAssertEqual(p.polish("dhaval jardosh here"),
                       "Dhaval Jardosh here")
    }

    func test_vocabularyPreservesTrailingPunctuation() {
        let p = TextPolisher(vocabulary: ["Dhaval"])
        XCTAssertEqual(p.polish("hi dhaval, how are you"),
                       "Hi Dhaval, how are you")
    }

    // MARK: - Break-after-pause spacing
    //
    // These cover the user-reported case where two speech bursts
    // separated by silence come back from the recognizer glued together
    // with no space between them, e.g. "first sentence.second sentence".
    // Our file-based recognition model relies on the polisher to make
    // these reads naturally.

    func test_insertsSpaceAfterPeriodWhenMissing() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertEqual(
            p.polish("first sentence.second sentence"),
            "First sentence. Second sentence"
        )
    }

    func test_insertsSpaceAfterQuestionMark() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertEqual(
            p.polish("how are you?i am fine"),
            "How are you? I am fine"
        )
    }

    func test_insertsSpaceAfterExclamation() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertEqual(
            p.polish("awesome!let's go"),
            "Awesome! Let's go"
        )
    }

    func test_insertsSpaceAfterComma() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertEqual(
            p.polish("one,two,three"),
            "One, two, three"
        )
    }

    func test_leavesAlreadyWellSpacedTextUntouched() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertEqual(
            p.polish("One. Two. Three."),
            "One. Two. Three."
        )
    }

    func test_preservesPauseBurstsAcrossLongInput() {
        // Simulates the user's two-minute dictation where Apple's
        // on-device recognizer returns multiple glued sentences.
        let p = TextPolisher(vocabulary: [])
        let raw = "this is the first thought.then the second.and finally the third,done"
        XCTAssertEqual(
            p.polish(raw),
            "This is the first thought. Then the second. And finally the third, done"
        )
    }

    // MARK: - Safety

    func test_doesNotCrashOnPunctuationOnlyInput() {
        let p = TextPolisher(vocabulary: [])
        XCTAssertNoThrow(p.polish("..."))
    }

    func test_doesNotCrashOnVeryLongInput() {
        let p = TextPolisher(vocabulary: ["Vani"])
        let long = Array(repeating: "hello world", count: 5000).joined(separator: " ")
        XCTAssertNoThrow(p.polish(long))
    }
}
