import XCTest

@testable import FlowCore

final class SpeechRepairsTests: XCTestCase {
  private func check(_ input: String, _ expected: String) {
    XCTAssertEqual(SpeechRepairs.apply(input), expected)
    XCTAssertEqual(SpeechRepairs.apply(expected), expected)
  }

  func testInterruptedPhrases() {
    check(
      "She needs still needs to pick a date and we want really want to help.",
      "She still needs to pick a date and we really want to help.")
    check(
      "They’re painting the or replacing the door.",
      "They’re painting or replacing the door.")
    check(
      "We discussed buying an and restoring an inn.", "We discussed buying and restoring an inn.")
    check("We were thinking about the about the tour.", "We were thinking about the tour.")
    check("I gave her her her notes back.", "I gave her her notes back.")
    check("Tell me what we should, what we should bring.", "Tell me what we should bring.")
    check("I was going to, I was going to drive.", "I was going to drive.")
    check(
      "We need to get the, we need to get the tickets now.",
      "We need to get the tickets now.")
    check(
      "If you want to, if you want to join us, just call.",
      "If you want to join us, just call.")
    check(
      "We need to, like, we need to get there early.",
      "We need to get there early.")
  }

  func testHesitation() {
    check("I’m ready. Like I want this finished soon.", "I’m ready. I want this finished soon.")
    check("And so like in terms of cost, we agree.", "And so in terms of cost, we agree.")
    check("Frankly, like I’m exhausted.", "Frankly, I’m exhausted.")
    check("We need to get a like larger basket.", "We need to get a larger basket.")
    check("Like I really do miss it.", "I really do miss it.")
    check("Honestly, like I learned so much.", "Honestly, I learned so much.")
  }

  func testKeepMeaningfulRepetitionAndQualification() {
    for text in [
      "She gave her her ticket.", "We checked in in Lisbon.", "He knows what we should do.",
      "I was going to knit, I was going to sew.", "We wanted to still want to sing.",
      "I might still need to ask.", "I want to, I really want to, but I can’t.",
      "I need to know whether I need to bring 12 or 20 chairs.",
      "They’re packing the blue and replacing the red.", "Like I want this job!",
      "Like I want this job?", "Like I said, I want this job.",
      "He stood like I really do when I’m nervous.", "I would like a red coat.",
      "We need to get a like amount.", "He gave us like twenty baskets.",
      "She might have like a dozen more.", "I don't like how it looks.",
      "Honestly, like I said beforehand, the price may vary.",
      "Frankly, like I told you, we need more time.", "We need to get a like new bike.",
      "Like I want this for myself, I want it for them.",
      "We need to get the old desk, we need to get the new one too.",
      "If you want to, if you really want to, I will.", "She wants to, I want to.",
      "We need to move the 15, we need to move the 16.", "We need to, we may need to leave.",
      "They want to double the, they want to double the payment.",
      "I was typing a and deleting a character.", "I want to use 10, I want to use 12.",
      "Honestly, like I learned from others, I'll teach by example.",
      "I was going to. I was going to drive.", "I was going to,\nI was going to drive.",
    ] { check(text, text) }
  }

  func testProtectLiterals() {
    for text in [
      "They said “I need still need to leave.”", "The note said 'I need still need to leave.'",
      "Run `I need still need to leave` now.", "git commit -m I need still need to leave",
      "echo I need still need to leave", "Use \u{22}I need still need to leave.\u{22}",
      "The text says ‘I need still need to leave.’", "We changed in the IN THE settings.",
      "See https://example.org/I need still need to leave.",
      "The key is test_need still need to leave.",
    ] { check(text, text) }
  }
}
