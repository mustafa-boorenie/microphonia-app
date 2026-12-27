import XCTest

@testable import FlowCore

final class IntentTests: XCTestCase {
  func testIndependentDirectionAndAuthorizationAreNotFillers() async {
    for raw in [
      "Go ahead and I'll meet you at the station.",
      "Go ahead and they will follow shortly.",
      "Please go ahead and I’ll meet you at the entrance.",
      "We need to go ahead and they will stay behind.",
      "Just go ahead and I'll catch up.",
      "Go ahead and release the funds. Thank you.",
      "Okay, go ahead and unlock the door.",
    ] {
      let copy = await OpenWhispr.edit(raw, style: .natural, library: Library()) { _ in raw }
      XCTAssertEqual(copy.text, raw)
      XCTAssertEqual(OpenWhispr.fallback(raw, style: .natural), raw)
    }
    XCTAssertFalse(Clean.safe("I'll catch up.", for: "Go ahead and I'll catch up."))
    XCTAssertEqual(
      Clean.basic("Could you go ahead and post the agenda?"), "Could you post the agenda?")
  }

  func testGuardDetectsChangedObjectBeyondADeterminer() {
    for (raw, swapped) in [
      (
        "Send the signed proposal but do not send the draft proposal.",
        "Send the draft proposal but do not send the signed proposal."
      ),
      (
        "We can record the car but never record the house.",
        "We can record the house but never record the car."
      ),
      (
        "The patient denies any recent vomiting but reports recent nausea.",
        "The patient denies any recent nausea but reports recent vomiting."
      ),
      (
        "Ship the box only to the warehouse and send the letter to the office.",
        "Ship the box only to the office and send the letter to the warehouse."
      ),
    ] {
      XCTAssertFalse(Clean.safe(swapped, for: raw))
    }
    XCTAssertTrue(
      Clean.safe("Do not send the signed report.", for: "Do not, um, send the signed report."))
    XCTAssertTrue(Clean.safe("Don't mail the invoice.", for: "Do not mail the invoice."))
  }
}
