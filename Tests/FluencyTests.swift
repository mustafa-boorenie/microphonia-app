import XCTest

@testable import FlowCore

final class FluencyTests: XCTestCase {
  private func check(_ input: String, _ expected: String) {
    XCTAssertEqual(Clean.basic(input), expected)
    XCTAssertEqual(Clean.basic(expected), expected)
  }

  func testRepeatedIntention() {
    check(
      "Then we're going to go ahead and we're going to paint the shutters.",
      "Then we're going to paint the shutters.")
    check("I’m going to I’m going to feed the ducks.", "I’m going to feed the ducks.")
    check("He said they've been they've been waiting.", "He said they've been waiting.")
    check(
      "If you can go ahead and reserve seats, I'll call.", "If you can reserve seats, I'll call.")
    check("Once the kettle boils, go ahead and add tea.", "Once the kettle boils, add tea.")
  }

  func testAbandonedStarts() {
    check("Show us how to how we can tie a bow.", "Show us how we can tie a bow.")
    check(
      "We packed for the beach and the for the hike.", "We packed for the beach and for the hike.")
    check("We left early so like we could swim.", "We left early so we could swim.")
    check("Why did it melt or like why did it crack?", "Why did it melt or why did it crack?")
    check("Like I think this is a sparrow.", "I think this is a sparrow.")
  }

  func testKeepDistinctClausesAndLiteralSpeech() {
    for text in [
      "I’m going to go ahead and they’re going to follow.",
      "We're going to Rome and we're going to Paris.",
      "I’m going to go ahead and I’m not going to wait.",
      "If you can go ahead and I'll follow, we should be fine.",
      "Once the bell rings, go ahead and I'll stay here.",
      "I wonder how to tell how we can help.",
      "I know how to, how to sew and how to knit.",
      "We bought the tickets and the map for the hike.",
      "Like I think about my garden, he thinks about his.",
      "Like I think this is easy!",
      "She's so like me.", "Do you like why they chose it?",
      "He said “I’m going to I’m going to paint.”",
      "Try `how to how we can` as an example.",
      "I’m going to.\nI’m going to feed the ducks.",
    ] { XCTAssertEqual(Clean.basic(text), text) }
  }

  func testSensitiveStylesKeepRepeatedWords() {
    let text = "We’re going to we’re going to confirm the schedule."
    for style in [Style.developer, .medical] {
      XCTAssertEqual(OpenWhispr.fallback(text, style: style), text)
    }
  }
}
