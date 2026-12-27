import XCTest

@testable import FlowCore

final class StructureTests: XCTestCase {
  private let lead =
    "We have been working with the local library to find a larger room for the volunteer meeting next week"

  private func runEdit(
    _ raw: String, _ expected: String, style: Style = .natural, library: Library = Library(),
    file: StaticString = #filePath, line: UInt = #line
  ) async {
    let edited = await OpenWhispr.edit(raw, style: style, library: library) { _ in raw }
    XCTAssertEqual(edited.text, expected, file: file, line: line)
    let twice = await OpenWhispr.edit(edited.text, style: style, library: library) { _ in
      edited.text
    }
    XCTAssertEqual(twice.text, expected, file: file, line: line)
  }

  func testBoundariesBetweenLongContextAndNewRequests() async {
    for (spoken, written) in [
      ("can you call them back tomorrow.", "Can you call them back tomorrow?"),
      ("and could you send a reminder to the team?", "And could you send a reminder to the team?"),
      ("so please let the organizers know.", "So please let the organizers know."),
      (
        "and then let's check the parking arrangements.",
        "And then let's check the parking arrangements."
      ),
      ("so I need to confirm the reservation.", "So I need to confirm the reservation."),
    ] {
      await runEdit(lead + ", " + spoken, lead + ". " + written)
    }
    let more =
      " They will be rearranging the tables and getting the microphones ready early on the day of the event before the doors open."
    await runEdit(
      lead + ", could you call them back tomorrow." + more,
      lead + ".\n\nCould you call them back tomorrow?" + more)
    let question =
      "Could you check with the local library about finding a larger room for the volunteer meeting next week"
    await runEdit(
      question + ", and can you reserve the projector?",
      question + "? And can you reserve the projector?")
  }

  func testGuardRejectionStillGetsFullRequest() async {
    let raw = lead + ", can you call them back tomorrow."
    let edited = await OpenWhispr.edit(raw, style: .natural, library: Library()) { _ in
      "Can you call them back tomorrow?"
    }
    XCTAssertEqual(edited.engine, "Rules (guard)")
    XCTAssertEqual(edited.text, lead + ". Can you call them back tomorrow?")
  }

  func testNoSplitInsideDependentClausesOrLiterals() async {
    for raw in [
      "If we get the room with enough seats for everyone at the volunteer meeting next week, can you book it?",
      "When you have a chance to check the dates for our next group of volunteer meetings, please call us.",
      "Given the number of guests expected at our annual volunteer meeting in the library next week, can you check this?",
      "The team asked whether we could move the training to the main library next week, and I need to check.",
      "I would like to know if we can change the reservation for the whole afternoon next week, so please check tomorrow.",
      "She asked, “" + lead + ", can you call them back tomorrow?”",
      lead + ", please do.",
      lead + ", and then the schedule will be ready tomorrow.",
      lead + ", and then let's check the parking arrangements.\nBring a pass.",
      "1. " + lead + ", can you call them back tomorrow?",
      "We are ready, can you call them?",
    ] { await runEdit(raw, raw) }
  }

  func testVocativeStaysWithTheQuestionInReportedSpeech() async {
    for address in ["hey", "hello", "hi Sam", "Dr Lee", "Taylor"] {
      let raw = lead + " and I asked, " + address + ", can you confirm the time for me?"
      await runEdit(raw, raw)
    }
  }

  func testFollowUpDirectionsStartANewParagraph() async {
    let background = lead + ". The staff has a few openings in the afternoon."
    let end = " This gives us enough time to contact everyone before the deadline."
    for request in [
      "Let's check that the projector works before the meeting.",
      "Make sure the new room has signs by the entrance.",
      "And then let's send a reminder to the volunteers.",
      "Let us ask the team whether they need a hand.",
      "Do not send another invitation until we confirm the time.",
    ] {
      await runEdit(background + " " + request + end, background + "\n\n" + request + end)
    }
    for continuation in [
      "Let us know.", "Making sure the room is ready takes time.",
      "Do not disturb is the name of a game we play.",
    ] {
      let raw = background + " " + continuation + end
      await runEdit(raw, raw)
    }
  }

  func testLongRestartAcrossRoutes() async {
    let text =
      "Tell me what we should, what we should do about the library meeting while the other room is being painted this week."
    await runEdit(text, text.replacingOccurrences(of: "what we should, ", with: ""))
    let short = "Tell me what we should, what we should do about the meeting."
    await runEdit(short, short)
    let split = lead + ".\n" + short
    await runEdit(split, split)
    await runEdit(text, text, style: .developer)
    await runEdit(text, text, style: .medical)
  }

  func testIntentionalStylesAndNewlines() async {
    let raw = lead + ", can you call them back tomorrow."
    for style in [Style.developer, .medical, .professional, .verbatim] {
      await runEdit(raw, raw, style: style)
    }
    var library = Library()
    library.instructions[Style.natural.rawValue] = "Leave commas alone."
    await runEdit(raw, raw, library: library)
  }
}
