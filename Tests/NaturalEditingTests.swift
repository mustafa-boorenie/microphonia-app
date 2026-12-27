import XCTest

@testable import FlowCore

final class NaturalEditingTests: XCTestCase {
  private func edit(
    _ raw: String, result: String? = nil, style: Style = .natural,
    library: Library = Library()
  ) async -> String {
    let output = await OpenWhispr.edit(raw, style: style, library: library) { _ in result ?? raw }
    return output.text
  }

  func testLostDestinationFallsBack() async {
    let raw =
      "It does not actually direct to the pending invoice, redirecting to the billing page. It fails. Can you check why and fix it?"
    let lost =
      "It does not actually direct to the billing page. It fails. Can you check why and fix it?"
    let output = await OpenWhispr.edit(raw, style: .natural, library: Library()) { _ in lost }
    XCTAssertEqual(output.engine, "Rules (guard)")
    XCTAssertEqual(output.text, raw)
  }

  func testGuardPreservesDetailsAndAllowsFillerRemoval() {
    let raw = "Please forward the signed copy of the proposal to the office before lunch today."
    for word in ["signed", "office", "before"] {
      XCTAssertFalse(Clean.safe(raw.replacingOccurrences(of: word + " ", with: ""), for: raw))
    }
    let clause = " going to review the revised plans with the rest of the team tomorrow morning?"
    for contraction in ["who’s", "who's"] {
      XCTAssertFalse(
        Clean.safe("Do we know whose" + clause, for: "Do we know " + contraction + clause))
    }
    let prefix = "Do we know who has the office’s spare key and "
    XCTAssertFalse(Clean.safe(prefix + "whose" + clause, for: prefix + "who’s" + clause))
    XCTAssertTrue(Clean.safe("Can you send it?", for: "So, can you send it?"))
    XCTAssertTrue(Clean.safe("Send it.", for: "Um, uh, send it."))
    XCTAssertTrue(Clean.safe("I need a new copy.", for: "I need, like, a new copy."))
    XCTAssertTrue(Clean.safe("Can you send it?", for: "Can you go ahead and send it?"))
  }

  func testNaturalCompletesAcceptedEdits() async {
    for (raw, expected) in [
      ("Please test it and. Send the results.", "Please test it and send the results."),
      ("We tried but. The doors were locked.", "We tried but the doors were locked."),
      ("Hello Sam, could you review the changes.", "Hello Sam,\n\nCould you review the changes?"),
      ("First, call the office. Second, send a note.", "1. Call the office.\n2. Send a note."),
    ] {
      let output = await edit(raw)
      XCTAssertEqual(output, expected)
      let repeated = await edit(output)
      XCTAssertEqual(repeated, expected)
    }
    let output = await edit(
      "Well we tried but. The doors were locked.",
      result: "Well, we tried but. The doors were locked!")
    XCTAssertEqual(output, "Well, we tried but the doors were locked!")
  }

  private let context =
    "We have been working with the local library to arrange a meeting for all the volunteers. They have a room available near the main entrance on Saturday."
  private let request =
    "Could you check with the team about when they can set up the chairs and bring the posters? We should have everything ready before the doors open."
  private let followup =
    "Separately, please confirm the budget for refreshments with the treasurer."

  func testBreaksLongRequestsAtSentenceBoundaries() async {
    let parts = [context, request, followup]
    let output = await edit(parts.joined(separator: " "))
    XCTAssertEqual(output, parts.joined(separator: "\n\n"))
    let repeated = await edit(output)
    XCTAssertEqual(repeated, output)
  }

  func testScratchpadKeepsTypedSpacingAcrossRewrite() async {
    let text = "\n  can you send the report today  \n"
    let output = await edit(text)
    XCTAssertEqual(
      Note.preservingMargins(of: text, around: output), "\n  Can you send the report today?  \n")
    XCTAssertEqual(Note.preservingMargins(of: text, around: text), text)
    XCTAssertEqual(Note.preservingMargins(of: text, around: ""), text)
  }

  func testPreservesBoundariesAndPreferences() async {
    let long = context + " " + request
    for raw in [
      "The office is closed. Could you try tomorrow?",
      "The text says 'We missed it but. The office was open.'",
      "They wrote ‘Please wait and. Check again.’",
      context + "\n" + request + " " + followup,
      context + " We asked Dr. A. Next to help with the doors. He was happy to help us.",
      context + " The notice said “Read this carefully. " + request + "”",
      context + " The notice said 'Read this carefully. " + request + "'",
      context + " Keep `read this. " + request + "` in the sample.",
      "We saw Robin and. Taylor waved back.",
    ] {
      let output = await edit(raw)
      XCTAssertEqual(output, raw)
    }
    for style in [Style.developer, .medical, .professional] {
      let output = await edit(long, style: style)
      XCTAssertEqual(output, long)
    }
    var library = Library()
    library.instructions[Style.natural.rawValue] = "Keep one paragraph and original punctuation."
    let output = await edit(long, library: library)
    XCTAssertEqual(output, long)
  }
}
