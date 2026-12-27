import XCTest

@testable import FlowCore

final class BoundariesTests: XCTestCase {
  private let discussion =
    "Several families offered to look after the public orchard as soon as it opened to visitors. The council agreed to pay for a new gate and extend the walking path past the old mill."
  private let details =
    "We kept a record of the changes and shared it with the other volunteers at the end of the season."

  private func check(
    _ input: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    let result = OpenWhispr.basicEdit(input, style: .natural, library: Library()).text
    XCTAssertEqual(result, expected, file: file, line: line)
    let repeated = OpenWhispr.basicEdit(result, style: .natural, library: Library()).text
    XCTAssertEqual(repeated, result, file: file, line: line)
  }

  func testSeparateDirectFollowUpQuestions() {
    let report =
      "The neighbors have offered to supply extra chairs and tables for the outdoor concert next weekend"
    for (spoken, question) in [
      ("could we borrow the awning as well.", "Could we borrow the awning as well?"),
      ("and then can you confirm the seating.", "And then can you confirm the seating?"),
      ("so will we need to hire a van?", "So will we need to hire a van?"),
    ] {
      check(report + ", " + spoken, report + ". " + question)
    }
    for raw in [
      "If the neighbors have offered to supply extra chairs and tables for the outdoor concert next weekend, could we borrow the awning as well?",
      report + ", and then we can stay until dark.",
      report + ", and then can you confirm the seating?\nBring a friend.",
      report + ", could we?",
    ] { check(raw, raw) }
  }

  func testAnnouncingAPlanStartsANewParagraph() {
    for next in [
      "So what we are going to do is post a map of the new trail by the gate.",
      "And so what I’m going to do next is ask the children to paint signs for the trees.",
      "What we're going to do is build a shelter long enough to store all the tools.",
    ] {
      check(discussion + " " + next, discussion + "\n\n" + next)
    }
    for next in [
      "What we're going to do depends entirely on the cost of materials and the weather.",
      "If the weather holds. What we're going to do is repair the old wall this weekend.",
      "We asked whether what we're going to do is possible on the current budget.",
    ] {
      check(discussion + " " + next, discussion + " " + next)
    }
  }

  func testStartANewTimePeriodWithItsSupportingDetails() {
    let history =
      discussion + " " + details
      + " The area near the river was still inaccessible to many of our older visitors."
    for opener in ["In 2012", "After May 2021", "Before 05/16", "Since March 3, 2019"] {
      let change = opener + ", the volunteers worked together to put in a ramp by the entrance."
      check(history + " " + change + " " + details, history + "\n\n" + change + " " + details)
    }
    for next in [
      "After that, we had to send a new map to the entire group.",
      "After you arrive, please let the rest of the group know where to meet.",
      "In 2012 the first group of volunteers came to work in the orchard.",
      "In Room 1204, our team kept copies of all the original plans and receipts.",
    ] {
      check(discussion + " " + next, discussion + " " + next)
    }
  }

  func testDateInAFollowUpQuestionKeepsTheQuestionsTogether() {
    let questions =
      "How many volunteers did you need to prepare for the first harvest festival and how many trees did they plant that year?"
      + " In 2018, did you ask the same team to help with the festival or did you ask for new volunteers from the local forestry school?"
    check(questions, questions)
  }

  func testOnlyDefaultNaturalDictation() {
    let raw =
      discussion
      + " In 2020, the forestry school established a new plot to grow a few experimental varieties."
    var library = Library()
    XCTAssertEqual(OpenWhispr.basicEdit(raw, style: .developer, library: library).text, raw)
    library.instructions[Style.natural.rawValue] = "Preserve paragraph boundaries."
    XCTAssertEqual(OpenWhispr.basicEdit(raw, style: .natural, library: library).text, raw)
  }
}
