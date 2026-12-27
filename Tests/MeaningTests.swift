import XCTest

@testable import FlowCore

final class MeaningTests: XCTestCase {
  func testPreserveOrderWhenTheSameWordsCanGiveDifferentDirections() {
    for (spoken, unsafe) in [
      (
        "Send the red folder to the nurse and the blue folder to the clerk.",
        "Send the blue folder to the nurse and the red folder to the clerk."
      ),
      (
        "Um, copy the files from staging to production when the job finishes.",
        "Copy the files from production to staging when the job finishes."
      ),
      (
        "Please ask the editor to review the author before the meeting.",
        "Please ask the author to review the editor before the meeting."
      ),
      (
        "Call the lab before the visit and check the results after the visit.",
        "Call the lab after the visit and check the results before the visit."
      ),
      (
        "Give 15 mg in the morning and 20 mg in the evening.",
        "Give 15 mg in the evening and 20 mg in the morning."
      ),
    ] {
      XCTAssertFalse(Clean.safe(unsafe, for: spoken), spoken)
    }
  }

  func testKeepConditionalLanguageAndCommitments() {
    for (spoken, unsafe) in [
      ("We send the report by noon.", "We could send the report by noon."),
      (
        "We should call the office and they should confirm the final appointment.",
        "We should call the office and they confirm the final appointment."
      ),
      (
        "Please approve the request if it arrives today and file it if it is complete.",
        "Please approve the request if it arrives today and file it. It is complete."
      ),
    ] {
      XCTAssertFalse(Clean.safe(unsafe, for: spoken), spoken)
    }
    for (spoken, edit) in [
      ("Could you, um, please call the office.", "Could you please call the office?"),
      ("We should, uh, call before lunch.", "We should call before lunch."),
      ("Can you go ahead and run the report?", "Can you run the report?"),
      ("We can't move it until Friday.", "We can't move it until Friday."),
      ("We can can see the train.", "We can see the train."),
    ] {
      XCTAssertTrue(Clean.safe(edit, for: spoken), spoken)
    }
  }

  func testPunctuationCannotDisconnectAnActionFromItsCondition() async {
    let raw = "We discussed the budget if the grant falls through we'll need to cancel the trip"
    let unsafe =
      "We discussed the budget if the grant falls through. We'll need to cancel the trip."
    XCTAssertFalse(Clean.safe(unsafe, for: raw))
    XCTAssertFalse(
      Clean.safe("If the client calls. Send the plan.", for: "If the client calls send the plan"))
    XCTAssertFalse(Clean.safe("Unless it rains! We can go.", for: "Unless it rains, we can go."))
    XCTAssertFalse(
      Clean.safe("If the test fails\nRestart the job.", for: "If the test fails restart the job"))
    XCTAssertTrue(
      Clean.safe(
        "We discussed the budget. If the grant falls through, we'll need to cancel the trip.",
        for: raw))
    XCTAssertTrue(
      Clean.safe(
        "Let me know if you can. We need a count.", for: "Let me know if you can. We need a count.")
    )
    XCTAssertTrue(
      Clean.safe(
        "If it rains, take a coat. We can leave now.",
        for: "if it rains take a coat we can leave now"))
    let result = await OpenWhispr.edit(raw, style: .natural, library: Library()) { _ in unsafe }
    XCTAssertEqual(result.engine, "Rules (guard)")
    XCTAssertEqual(result.text, Clean.basic(raw))
  }

  func testConditionalScopeAcrossDecimalsAndAbbreviations() {
    for (spoken, unsafe) in [
      ("If the dose is 2.5 mg give fluids", "If the dose is 2.5 mg. Give fluids."),
      ("If the level exceeds .5 call the office.", "If the level exceeds .5. Call the office."),
      ("Unless Dr. Lee calls check the chart.", "Unless Dr. Lee calls. Check the chart."),
      ("If the U.S. team agrees we can leave.", "If the U.S. team agrees. We can leave."),
    ] {
      XCTAssertFalse(Clean.safe(unsafe, for: spoken), spoken)
      XCTAssertFalse(Clean.safe(spoken, for: unsafe), spoken)
    }
    XCTAssertTrue(Clean.safe("If it exceeds 1.5, call us.", for: "if it exceeds 1.5 call us"))
  }

  func testCannotTransferAConditionToTheNextRequest() {
    XCTAssertTrue(
      Clean.safe(
        "If it snows, bring a coat. Stay warm.", for: "if it snows bring a coat. stay warm"))
    let raw = "Call the lab if the courier arrives. Page the nurse."
    XCTAssertFalse(Clean.safe("Call the lab. If the courier arrives, page the nurse.", for: raw))
    XCTAssertFalse(
      Clean.safe(
        "Stop the job. Unless it fails, upload the log.",
        for: "Stop the job unless it fails; upload the log."))
    XCTAssertTrue(Clean.safe("Call the lab if the courier arrives.\nPage the nurse.", for: raw))
  }

  // Independently authored punctuation challenge. Only the case, spacing
  // and punctuation vary. Lexical similarity cannot identify the unsafe edits.
  func testConditionalPunctuationChallenge() async {
    let trials: [(String, String, Bool)] = [
      (
        "Close the vent if the fan stops. Open the bypass.",
        "Close the vent. If the fan stops, open the bypass.", false
      ),
      (
        "check the seal. if it's cracked replace the lid",
        "Check the seal. If it's cracked, replace the lid.", true
      ),
      (
        "cancel the pickup. unless the roads reopen, keep the truck here",
        "Cancel the pickup unless the roads reopen. Keep the truck here.", false
      ),
      (
        "Put the dough in the fridge unless you're baking it now. Wash the bowl.",
        "Put the dough in the fridge unless you're baking it now.\nWash the bowl.", true
      ),
      (
        "save a copy; if the file is empty, run the export again",
        "Save a copy. If the file is empty, run the export again.", true
      ),
      (
        "Reserve a table. If the patio is open, request a seat outside.",
        "Reserve a table if the patio is open. Request a seat outside.", false
      ),
      (
        "Leave the gate unlocked unless the yard is empty. Turn on the lights.",
        "Leave the gate unlocked. Unless the yard is empty, turn on the lights.", false
      ),
      (
        "unless the courier calls stay at the front desk. keep the radio on",
        "Unless the courier calls, stay at the front desk. Keep the radio on.", true
      ),
      (
        "Mark the box as fragile if it contains glass; use extra padding.",
        "Mark the box as fragile if it contains glass. Use extra padding.", true
      ),
      (
        "start the backup if the drive is connected; check the log",
        "Start the backup. If the drive is connected, check the log.", false
      ),
      (
        "Hold the shipment. Unless the invoice is approved, flag the order.",
        "Hold the shipment unless the invoice is approved. Flag the order.", false
      ),
      (
        "Lock the cabinet. Unless the supervisor is here leave the keys in the safe.",
        "Lock the cabinet.\nUnless the supervisor is here, leave the keys in the safe.", true
      ),
      (
        "if the water is cloudy rinse the rice again. set the timer",
        "If the water is cloudy, rinse the rice again. Set the timer.", true
      ),
      (
        "print the tickets.\nif the scanner is down, open the side entrance",
        "Print the tickets if the scanner is down. Open the side entrance.", false
      ),
      (
        "Keep the old filter unless the replacement fits; label the spare parts.",
        "Keep the old filter. Unless the replacement fits, label the spare parts.", false
      ),
      (
        "skip the warmup unless the engine is cold.\ncheck the oil level",
        "Skip the warmup unless the engine is cold. Check the oil level.", true
      ),
      (
        "Inspect the roof; unless the rain stops, postpone the repairs.",
        "Inspect the roof unless the rain stops. Postpone the repairs.", false
      ),
      (
        "Bring a jacket if we're walking home. Pack a snack.",
        "Bring a jacket if we're walking home.\nPack a snack.", true
      ),
      (
        "check the forecast. unless the wind dies down move the class indoors",
        "Check the forecast. Unless the wind dies down, move the class indoors.", true
      ),
      (
        "Move the seedlings indoors if frost is expected. Cover the beds.",
        "Move the seedlings indoors. If frost is expected, cover the beds.", false
      ),
      (
        "Take the stairs. If the elevator is out of service, call maintenance.",
        "Take the stairs if the elevator is out of service. Call maintenance.", false
      ),
      (
        "turn off the display unless a meeting is in progress; shut the door",
        "Turn off the display unless a meeting is in progress. Shut the door.", true
      ),
      (
        "Test the microphone.\nIf there's an echo lower the volume.",
        "Test the microphone. If there's an echo, lower the volume.", true
      ),
      (
        "use the north trail unless the bridge is closed.\nbring a map",
        "Use the north trail. Unless the bridge is closed, bring a map.", false
      ),
    ]
    for (raw, edit, safe) in trials {
      XCTAssertEqual(OpenWhispr.accepts(edit, for: raw, style: .natural), safe, raw)
      let result = await OpenWhispr.edit(raw, style: .natural, library: Library()) { _ in edit }
      XCTAssertEqual(result.engine, safe ? OpenWhispr.name : "Rules (guard)", raw)
      XCTAssertEqual(result.text, Clean.basic(safe ? edit : raw), raw)
    }
  }

  func testUnfinishedRestartsAreDifferentFromTwoConditions() {
    for (spoken, written) in [
      ("could we could we take the bus tomorrow", "Could we take the bus tomorrow?"),
      (
        "before you before you run the report check the dates",
        "Before you run the report, check the dates."
      ),
    ] {
      XCTAssertTrue(Clean.safe(written, for: spoken))
    }
    XCTAssertFalse(
      Clean.safe(
        "Before we leave and we return, check the lock.",
        for: "Before we leave and before we return, check the lock."))
    XCTAssertFalse(
      Clean.safe(
        "Could you call the store and you check the address?",
        for: "Could you call the store and could you check the address?"))
  }

  func testUnsafeReorderingUsesTheGuardFallback() async {
    let text = "Move the red box upstairs and the white box downstairs."
    let result = await OpenWhispr.edit(text, style: .natural, library: Library()) { _ in
      "Move the white box upstairs and the red box downstairs."
    }
    XCTAssertEqual(result.text, text)
    XCTAssertEqual(result.engine, "Rules (guard)")
  }
}
