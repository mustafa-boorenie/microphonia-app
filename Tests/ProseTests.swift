import XCTest

@testable import FlowCore

final class ProseTests: XCTestCase {
  func testPreservesAssentAndSofteningAtTheStartOfRequests() {
    for (raw, expected) in [
      ("Just go ahead and book the appointment.", "Just go ahead and book the appointment."),
      ("Yeah, go ahead and order the tickets.", "Yeah, go ahead and order the tickets."),
      ("Okay, just go ahead and call them.", "Okay, just go ahead and call them."),
      ("Go ahead and send the file.", "Go ahead and send the file."),
      ("Very very helpful.", "Very, very helpful."),
      ("It's very very old.", "It's very very old."),
    ] {
      XCTAssertEqual(Clean.basic(raw), expected)
      XCTAssertEqual(Clean.basic(expected), expected)
    }
    XCTAssertFalse(Clean.safe("Send it.", for: "Yeah, go ahead and send it."))
    XCTAssertFalse(Clean.safe("Send it.", for: "Just go ahead and send it."))
  }

  func testStandaloneQuestionsKeepIndirectClausesAndInstructions() {
    for (input, expected) in [
      ("Is there an earlier train.", "Is there an earlier train?"),
      ("Should I call the office.", "Should I call the office?"),
      ("How do we run the demo.", "How do we run the demo?"),
      ("Where can I find the notes.", "Where can I find the notes?"),
      ("Why did they reschedule.", "Why did they reschedule?"),
      (
        "Are there alternatives. If so, can you send a link.",
        "Are there alternatives? If so, can you send a link?"
      ),
      ("So, can you check this.", "So, can you check this?"),
      ("Could I have a copy.", "Could I have a copy?"),
      ("Would it be possible to reschedule.", "Would it be possible to reschedule?"),
    ] { XCTAssertEqual(Clean.basic(input), expected) }
    for input in [
      "How we use it matters.", "When we finish, call me.", "Where I live, it rains.",
      "Tell me when you will arrive.", "Have the team send the minutes.",
      "Should I fail, call the office.", "Is there a question? Yes.",
      "What I want to do is fix the leak.", "How to make pasta.",
      "Would you mind if we moved it?", "The text reads “Where can we go.”",
    ] { XCTAssertEqual(Clean.basic(input), input) }
  }

  private let context =
    "The conference room was booked for the entire afternoon. The organizers were expecting a much larger audience than they could accommodate at the original venue."
  private let rest =
    "The registrations are still coming in and the deadline is more than a week away."

  func testSeparatesNewRequestsFromLongContext() {
    for next in [
      "Is there another room that can hold the entire group?",
      "So I want to check the details of our reservation.",
      "Now, we have to consider the cost of renting a tent.",
      "And then if it rains, we should move the tables indoors.",
      "For example, the mail room would also be large enough.",
      "Should I check the booking for next week as well?",
      "How do we update everyone in time for the move?",
    ] {
      let raw = context + " " + next + " " + rest
      XCTAssertEqual(Clean.paragraphs(raw), context + "\n\n" + next + " " + rest)
    }
    let prose = context + " " + rest
    XCTAssertEqual(
      Clean.paragraphs(prose + " Could you check that today?"),
      prose + "\n\nCould you check that today?")
    XCTAssertEqual(Clean.paragraphs(prose + " We agree."), prose + " We agree.")
    let numbered =
      context
      + " 1. Please read the instructions. 2. Please speak to the event organizer before you change your reservation."
    XCTAssertEqual(Clean.paragraphs(numbered), numbered)
  }

  func testGroupsLongUnbrokenProseWithoutSplittingAfterAbbreviations() {
    let prose = context + " " + rest + " " + context + " " + rest
    let coda =
      "We looked at three more venues and managed to secure a much larger room in the same building."
    XCTAssertEqual(Clean.paragraphs(prose + " " + coda), prose + "\n\n" + coda)
    for prefix in ["Dr.", "Mr.", "U.S.", "e.g.", "Prof."] {
      let raw =
        prose + " " + prefix
        + " Next and the other organizers confirmed the final date of the meeting."
      XCTAssertEqual(Clean.paragraphs(raw), raw)
    }
  }
}
