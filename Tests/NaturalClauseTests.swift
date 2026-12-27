import XCTest

@testable import FlowCore

final class NaturalClauseTests: XCTestCase {
  func testConsecutiveRuleEditsUseCurrentUTF16Offsets() {
    let lead = "🔬 Café \u{1F469}\u{200D}\u{1F4BB} e\u{301}日本語"
    let input = lead + " um, I I can send this for ten dollars. Um, can we do that."
    XCTAssertEqual(Clean.basic(input), lead + " I can send this for $10. Can we do that?")
    let prose =
      lead
      + ". I'm not sure as to why even though it was ready, we waited. We're making minor. Changes."
    XCTAssertEqual(
      DictationLayout.apply(prose),
      lead + ". I'm not sure why, even though it was ready, we waited. We're making minor changes.")
  }
  func testGeneratedListItemsReceiveProseRepairsButUserLineBreaksArePreserved() async {
    let first = "These are the changes I want for our next planning session:"
    let raw =
      first
      + " First, fix the manifest. Second, send a copy. Third, check the supplies. I'm. Feel like I should review the details again."
    let listed = Clean.basic(raw)
    XCTAssertTrue(listed.contains("\n3. "))
    let expected = listed.replacingOccurrences(of: "I'm. Feel", with: "I feel")
    XCTAssertNotEqual(expected, listed)
    let library = Library()
    XCTAssertEqual(OpenWhispr.basicEdit(raw, style: .natural, library: library).text, expected)
    XCTAssertEqual(OpenWhispr.basicEdit(listed, style: .natural, library: library).text, listed)
    let shared = await OpenWhispr.edit(raw, style: .natural, library: library) { _ in raw }
    XCTAssertEqual(shared.text, expected)
    let quote = listed.replacingOccurrences(of: "I'm. Feel", with: "“I'm. Feel”")
    XCTAssertEqual(DictationLayout.apply(quote), quote)
    let freeform = "Dear team,\nI'm. Feel like I should be there."
    XCTAssertEqual(DictationLayout.apply(freeform), freeform)
  }
  private func check(
    _ raw: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertEqual(DictationLayout.apply(raw), expected, file: file, line: line)
    XCTAssertEqual(DictationLayout.apply(expected), expected, file: file, line: line)
  }

  func testParentheticalClausesRetainBothConditions() {
    check(
      "I'm not sure as to why even though we sent the application, it still shows as incomplete.",
      "I'm not sure why, even though we sent the application, it still shows as incomplete.")
    check(
      "Could you explain why even if I press the button, the screen won't change?",
      "Could you explain why, even if I press the button, the screen won't change?")
    for raw in [
      "I'm not sure as to why even though I keep asking.",
      "Please check why even if it works.",
      "Explain why even though, while and because are conjunctions.",
      "Can you explain why, even if we have time, we can't visit?",
      "They asked me to write “why even if I know, I won't say.”",
    ] { check(raw, raw) }
  }

  func testReattachesLonePluralObjectToAdjective() {
    check(
      "They said we were making temporary. Changes. Can we review that?",
      "They said we were making temporary changes. Can we review that?")
    check("We're doing minor. Repairs.", "We're doing minor repairs.")
    check("I want to make important. Updates.", "I want to make important updates.")
    for raw in [
      "The role was temporary. Changes followed.",
      "We're making minor. Repairs start soon.",
      "It was only temporary. Repairs.",
      "We were making significant. Plans?",
      "Review the word temporary. Changes.",
      "He said “We are making minor. Repairs.”",
      "We were doing minor.\nRepairs.",
      "We're making minor. APIs.",
    ] { check(raw, raw) }
  }

  func testQuestionsAboutNamedControls() {
    check("What is Start Recording button?", "What is the Start Recording button?")
    check("And what is Check Spelling step?", "And what is the Check Spelling step?")
    check("Where is Project Settings menu?", "Where is the Project Settings menu?")
    for raw in [
      "What is the New Project button?", "What is my New Project button?",
      "What is free fall?", "Is New Project step two?", "What is Save_As button?",
      "What is a Check Spelling step?", "What is The Next Step?",
      "Tell me what is Project Settings menu.", "What is “Check Spelling” step?",
      "Why is New Project button text blue?", "Where is New York?",
    ] { check(raw, raw) }
  }

  func testExplicitReversalKeepsCorrectedNounAndNegation() {
    check(
      "Send the invitation to registered members, or sorry, members who aren't registered.",
      "Send the invitation to members who aren't registered.")
    check(
      "I'm interested in public domain works, or sorry, works that are not public domain.",
      "I'm interested in works that are not public domain.")
    for raw in [
      "Include local partners, or sorry, members who aren't local.",
      "Please include local partners, or rather, partners who aren't local.",
      "Invite local partners, or sorry, partners who aren't available.",
      "Only include local partners, or sorry, partners who aren't local.",
      "I didn't invite local partners, or sorry, partners who aren't local.",
      "I want both local partners, or sorry, partners who aren't local.",
      "Send it to two registered users, or sorry, users who aren't registered.",
      "Give me the positive results, or sorry, results that are not positive.",
      "Give it to active patients, or sorry, patients who are not active.",
      "Send it to registered voters, or sorry, voters who aren't registered.",
      "Give it to active users, or sorry, users that aren't active, unless they opt out.",
      "I want access to active users, or sorry, users that aren't active yet.",
      "Tell the group “Send it to local partners, or sorry, partners who aren't local.”",
    ] { check(raw, raw) }
  }

  func testRepairsAbandonedSubjectBeforeFirstPersonClause() {
    check("It's I need to think about it.", "I need to think about it.")
    check(
      "It's I want to stay here. I'm. Feel like I should stay.",
      "I want to stay here. I feel like I should stay.")
    for raw in [
      "It's I who should decide.", "It's I, not you.", "It's I want to stay or I want to go.",
      "The first line is: It's I want to start.", "It's I want to start?",
      "I’m. Feel the difference.", "I'm. Feel like the trip was too short.",
      "She said “It's I need to think about it.”",
    ] { check(raw, raw) }
  }
}
