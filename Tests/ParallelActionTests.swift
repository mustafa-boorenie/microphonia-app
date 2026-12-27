import XCTest

@testable import FlowCore

final class ParallelActionTests: XCTestCase {
  private func check(
    _ input: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertEqual(Clean.formatProse(input), expected, file: file, line: line)
    XCTAssertEqual(Clean.formatProse(expected), expected, file: file, line: line)
  }

  func testParallelActionsStayUnderTheSameRequest() {
    check(
      "Let's check the address on the order and print the new labels, and attach the packing slip. Could you do that today?",
      "Let's check the address on the order, print the new labels, and attach the packing slip. Could you do that today?"
    )
    check(
      "Please send Ms. Jones her invitation and give Prof. Hall his ticket, and call Dr. Roberts about Friday.",
      "Please send Ms. Jones her invitation, give Prof. Hall his ticket, and call Dr. Roberts about Friday."
    )
    check(
      "Let's check the list and print the invitations, and attach the map. And send the invitations. And keep the draft.",
      "Let's check the list, print the invitations, and attach the map. Send the invitations. Keep the draft."
    )
    for input in [
      "Let's check the address and phone number, and attach the packing slip.",
      "Let's check the address and print the labels, and attach the receipt only after approval.",
      "Let's check the address and print the labels, and attach the receipt if we get approval.",
      "Let's check if they can print the tickets and send the forms, and call the volunteers.",
      "Let's check the labels and print the labels, and print the labels again.",
      "Please ask her to check the address and print the labels, and attach the receipt.",
      "Let's review the note that says to call the agency and check the dates, and send the forms.",
      "Let's check the tickets and print the forms, and sign the letter once approved.",
      "Let's send the documents to the staff and ask them to call the office, and wait for approval.",
      "She said to check the address and print the labels, and attach the receipt.",
      "He said “Let's check the address and print the labels, and attach the receipt.”",
    ] { check(input, input) }
  }

  func testConsecutiveDirectedRequests() {
    check(
      "Let's confirm the schedule for the entire week. And send the invitations to the volunteers. And keep the original draft in the shared folder.",
      "Let's confirm the schedule for the entire week. Send the invitations to the volunteers. Keep the original draft in the shared folder."
    )
    for input in [
      "She mentioned the schedule. And send the invitations to the volunteers. And keep the original draft in the shared folder.",
      "Please check the schedule. And send the invitations to the volunteers. And keep going.",
      "Please check the schedule. The clerk gave instructions. And send the invitations to the volunteers. And keep the original draft in the shared folder.",
      "Please check the schedule. And send the invitations to the volunteers. And keep the original draft once the committee approves.",
      "Please check the schedule. She asked us to send the invitations. And call the guests in advance. And keep the draft in the folder.",
      "Please check the schedule. And send the invitations to the volunteers. And keep the original draft only if required.",
      "Please check the schedule. And send the invitations to the volunteers. And tell them I said “Yes.”",
      "Please check the schedule. And send the invitations to the volunteers.",
    ] { check(input, input) }
  }

  func testExplicitFinalStepReplacesLastOrdinal() {
    check(
      "First check the addresses on the invitation list. Second print the new envelopes. Finally send them out once approved.",
      "1. Check the addresses on the invitation list.\n2. Print the new envelopes.\n3. Send them out once approved."
    )
    for input in [
      "First check the addresses. Third print the envelopes. Finally send them out.",
      "First check the addresses. Finally print the envelopes. Third send them out.",
      "First check the addresses. Second print the envelopes. Finally the office closed.",
    ] { check(input, input) }
  }
}
