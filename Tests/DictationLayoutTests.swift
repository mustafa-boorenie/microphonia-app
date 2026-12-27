import XCTest

@testable import FlowCore

final class DictationLayoutTests: XCTestCase {
  private func check(
    _ spoken: String, _ edited: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertEqual(Clean.formatProse(spoken), edited, file: file, line: line)
    XCTAssertEqual(Clean.formatProse(edited), edited, file: file, line: line)
  }

  func testBreaksLongChainsOfIndependentInstructions() {
    check(
      "Please review all the travel expenses for the team retreat in May, and send the report to the office, and keep the original receipts.",
      "Please review all the travel expenses for the team retreat in May. Send the report to the office. Keep the original receipts."
    )
    check(
      "Yeah, go ahead and save the complete meeting notes in the shared folder now, and fix the headings if that's possible, and update the summary when all of that’s done, and keep going.",
      "Yeah, go ahead and save the complete meeting notes in the shared folder now. Fix the headings if that's possible. Update the summary when all of that’s done, and keep going."
    )
    check(
      "Please review the budget that we discussed together at the annual meeting, and then send the revisions to the committee, and then check the dates for conflicts.",
      "Please review the budget that we discussed together at the annual meeting. Then send the revisions to the committee. Then check the dates for conflicts."
    )
  }

  func testSyncAndResumeAreIndependentOperations() {
    check(
      "Sync the notes with our shared folder at the end of the day, and update the project board, and resume the next review.",
      "Sync the notes with our shared folder at the end of the day. Update the project board. Resume the next review."
    )
    check(
      "I logged in, it successfully retrieved the data.",
      "I logged in. It successfully retrieved the data.")
  }

  func testConditionsCanGovernAnEntireChainFromEitherEnd() {
    let start = "Please review all the expense reports from the annual meeting"
    let end = ", and send the invoices to the office, and archive the original files"
    for condition in [
      "when the team approves", "once the manager approves", "while the office is open",
      "without sharing the original data", "assuming the numbers match", "pending final approval",
      "as soon as you hear back", "in case the network fails", "provided the dates are correct",
    ] {
      let trailing = start + end + " " + condition + "."
      let early = start + " " + condition + end + "."
      check(trailing, trailing)
      check(early, early)
    }
  }

  func testKeepsConditionsNegationsAndLiteralTextIntact() {
    for raw in [
      "Please review the proposal from the finance team for next month, and send the report to the office, and keep the receipts only if authorized.",
      "Let's review the proposal from the finance team for next month, and send the report to the office, and keep the original receipts.",
      "Please check all the numbers that I gave you for our last three meetings, and delete the archive unless the project manager asks, and keep going.",
      "Please review all the travel expenses if you have approval to proceed, and send the report to the office, and keep the original receipts.",
      "If you can, please review all the travel expenses with the team in May, and send the report to the office, and keep the original receipts.",
      "Do not review all the travel expenses with the team this month, and send the report to the office, and keep the original receipts.",
      "Please don't review the receipts I gave you at our last meeting, and send the report to the office, and keep the original receipts.",
      "Please review every document we discussed at the meeting on Tuesday, and send the report only if the budget is approved, and keep the original receipts.",
      "I asked them to review all the travel expenses with everyone, and send the report to the office, and keep the original receipts.",
      "Please remember to review all the travel expenses with everyone, and send the report to the office, and keep the original receipts.",
      "Please review the following sentence: “Please review all the travel expenses for the company, and send a memo to the office, and keep the original receipts.”",
      "Please review everything in the shared folder on the main server, and check the settings in client_id, and send a reply tomorrow.",
      "Please review everything in the shared folder on the main server, and check the settings in src/app.js, and send a reply tomorrow.",
      "Please check the door, and fix the lock, and close the window.",
      "Please list the words read, write, and send in the right order, and check the spelling, and tell me the result.",
    ] { check(raw, raw) }
  }

  func testConnectsBrokenContinuationsAndFixesActionSplices() {
    for (spoken, written) in [
      (
        "I want to know whether the original schedule still works for the rest of the group. Or not, and we can decide tomorrow.",
        "I want to know whether the original schedule still works for the rest of the group or not, and we can decide tomorrow."
      ),
      (
        "I signed in, it immediately opened a second window.",
        "I signed in. It immediately opened a second window."
      ),
      (
        "I click on the link, it just reloads the current page.",
        "I click on the link. It just reloads the current page."
      ),
      (
        "I clicked the button, it didn't show the confirmation.",
        "I clicked the button. It didn't show the confirmation."
      ),
      (
        "We are talking about How we can make this easier.",
        "We are talking about how we can make this easier."
      ),
      ("The file is not being Correctly saved.", "The file is not being correctly saved."),
      (
        "Let me know and then. We’ll review the details.",
        "Let me know and then we’ll review the details."
      ),
    ] { check(spoken, written) }
    for raw in [
      "Tell me what you think. Or not, as you prefer.",
      "If I click the button, it just reloads the page.",
      "I signed in, it seems, for the last time.",
      "I clicked the button when it flashed, it just turned green.",
      "I saw the phrase whether cats are hungry. Or not?",
      "Follow the comment in client_id. I signed in, it just showed a spinner.",
      "Let's talk about How to Train Your Dragon.",
      "I checked the numbers now and then. We'll meet again soon.",
      "She said “I signed in, it immediately opened a second window.”",
    ] { check(raw, raw) }
  }

  func testParallelRequestsWithoutSpokenCommas() {
    let heading = "The plan for next week's meeting:"
    let raw =
      " First send the invitation to all our guests. Second check the seating arrangements. Third confirm the catering order."
    check(
      heading + raw,
      heading
        + "\n1. Send the invitation to all our guests.\n2. Check the seating arrangements.\n3. Confirm the catering order."
    )
    for text in [
      "First class was full. Second class had room. Third class was closed.",
      "First call the office. Third confirm the order. Second find out why.",
      "First send the invitations. Second check the address. Third confirm the time. Fifth review the budget.",
      "First take a look. Second check the form.",
      "First send the invitation. Second check the date. Third do not call.",
      "First check the count. Second check the guest list. Third check the seating. Is that enough?",
    ] { check(text, text) }
  }

  func testNumberedPlanHasAnEnd() {
    let intro =
      "The goals of our workshop are:\n1. To meet the other volunteers.\n2. To learn how to organize events.\n3. To collect ideas for the next meeting."
    let coda =
      "So, what we're going to do is ask the team to share an idea and then find a partner for the exercise."
    check(intro + " " + coda, intro + "\n\n" + coda)
    for text in [
      intro + " Make sure it is an interesting idea.",
      intro + " Now, let's start.",
      intro + "\n" + coda,
      intro.replacingOccurrences(of: "2. ", with: "4. ") + " " + coda,
      intro + " She said “" + coda + "”",
    ] { check(text, text) }
  }
}
