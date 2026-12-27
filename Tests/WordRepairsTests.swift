import XCTest

@testable import FlowCore

final class WordRepairsTests: XCTestCase {
  func testMisheardWordsSurvive() {
    for (input, edit) in [
      ("Can you check weather the server is running?", "Can you check whether the server is running?"),
      ("Please free up some face on the disk.", "Please free up some space on the disk."),
      ("We need to right a test for that.", "We need to write a test for that."),
      ("Push it to get hub when you're done.", "Push it to GitHub when you're done."),
      ("The config is stored in a Jason file.", "The config is stored in a JSON file."),
      ("Your welcome to join if your free.", "You're welcome to join if you're free."),
    ] {
      XCTAssertTrue(OpenWhispr.accepts(edit, for: input, style: .natural), input)
      XCTAssertFalse(OpenWhispr.accepts(edit, for: input, style: .medical), input)
    }
  }

  func testSpokenCorrectionsSurvive() {
    for (input, edit) in [
      ("Send it to Mark, sorry, to Maria before lunch.", "Send it to Maria before lunch."),
      ("Make the header blue. Scratch that, make it green.", "Make the header green."),
      ("We have four, I mean five, open tickets.", "We have five open tickets."),
      ("I'll call you tonight. No, I'll call you tomorrow.", "I'll call you tomorrow."),
      ("Book the small room, or rather the large room, for Friday.", "Book the large room for Friday."),
    ] {
      XCTAssertTrue(OpenWhispr.accepts(edit, for: input, style: .natural), input)
    }
  }

  func testMeaningStaysGuarded() {
    for (input, edit) in [
      ("Give him the report today.", "Give her the report today."),
      ("We should increase the limit.", "We should decrease the limit."),
      ("Turn on the cleanup toggle.", "Turn off the cleanup toggle."),
      ("Pay him forty dollars.", "Pay him fifty dollars."),
      ("Do not delete the draft.", "Do now delete the draft."),
      ("Ask Mark about the run.", "Ask Mary about the run."),
      ("Mark said it works.", "Mike said it works."),
      ("Send it to Mark, and to Maria.", "Send it to Maria."),
      ("We met Bob, actually, Alice came too.", "We met Alice came too."),
      ("The pain is in the left flank.", "The pain is in the right flank."),
    ] {
      XCTAssertFalse(OpenWhispr.accepts(edit, for: input, style: .natural), input)
    }
  }
}
