import XCTest

@testable import FlowCore

final class CleanupTests: XCTestCase {
  func testFillersAndRepetitions() {
    XCTAssertEqual(
      Clean.basic("Um, I I think we should, uh, follow up."), "I think we should follow up.")
    XCTAssertEqual(
      Clean.basic("So basically, can you can you send the link?"), "Can you send the link?")
    XCTAssertEqual(Clean.basic("he he he he said yes"), "He said yes.")
    XCTAssertEqual(Clean.basic("I'm, like, ready to leave."), "I'm ready to leave.")
    XCTAssertEqual(Clean.basic("I like it very very much."), "I like it very very much.")
    XCTAssertEqual(Clean.basic("We had had two calls."), "We had had two calls.")
    XCTAssertEqual(Clean.basic("Well, I don't know."), "Well, I don't know.")
  }

  func testLocalStutterRepair() {
    for (input, expected) in [
      ("I'm I'm ready.", "I'm ready."),
      ("We’re we’re we’re running late.", "We’re running late."),
      ("I think they'll they'll call today.", "I think they'll call today."),
      ("They've, um, they've arrived.", "They've arrived."),
      ("Please come come up with a title.", "Please come up with a title."),
      ("Let's check check in tomorrow.", "Let's check in tomorrow."),
      ("And then follow follow up on Friday.", "And then follow up on Friday."),
    ] {
      XCTAssertEqual(Clean.basic(input), expected)
      XCTAssertEqual(Clean.basic(expected), expected)
    }
  }

  func testOnlyRemoveClearConversationalFillers() {
    for (input, expected) in [
      ("Like I want to call her.", "I want to call her."),
      ("It works. Like I need to test it.", "It works. I need to test it."),
      ("Like, honestly, I prefer the blue.", "Honestly, I prefer the blue."),
      ("Let us like ask for feedback.", "Let us ask for feedback."),
    ] { XCTAssertEqual(Clean.basic(input), expected) }
    for text in [
      "And then wait for approval.", "So what if it rains?", "Like I said earlier, wait.",
      "I like that.", "Like most people, I agree.", "Like I want to do that!",
      "Like I need to explain?", "I basically agree.",
      "No, no, never.", "Come, come now.", "I'm sure I'm ready.",
      "It’s my turn. It’s your turn.", "She said “I'm I'm ready.”",
      "I won't won't agree.", "The check check box remains hidden.",
    ] { XCTAssertEqual(Clean.basic(text), text) }
  }

  func testSpokenLayout() {
    XCTAssertEqual(
      Clean.basic("Title colon new line new line. Start here."), "Title:\n\nStart here.")
    XCTAssertEqual(
      Clean.basic("First sentence. New line, new line. Second sentence."),
      "First sentence.\n\nSecond sentence.")
    XCTAssertEqual(Clean.basic("Line one. New line. Line two."), "Line one.\nLine two.")
    XCTAssertEqual(Clean.basic("Hi Rowan, can you help me?"), "Hi Rowan,\n\nCan you help me?")
    XCTAssertEqual(Clean.basic("Hey there, let's meet."), "Hey there, let's meet.")
    XCTAssertEqual(Clean.basic("Do you want a new line here?"), "Do you want a new line here?")
    XCTAssertEqual(
      Clean.basic("One, read the API, and two, add tests."), "1. Read the API\n2. Add tests.")
    XCTAssertEqual(
      Clean.basic("Our plan. Number one, build it. Number two, test it. And then three, ship it."),
      "Our plan:\n1. Build it.\n2. Test it.\n3. Ship it.")
  }

  func testRequestFlow() {
    XCTAssertEqual(Clean.basic("Can you go ahead and run the tests?"), "Can you run the tests?")
    XCTAssertEqual(Clean.basic("I went ahead and I mailed it."), "I mailed it.")
    XCTAssertEqual(
      Clean.basic("Please look for the for the other update."), "Please look for the other update.")
    XCTAssertEqual(
      Clean.basic("We need to run it and. Check the results."),
      "We need to run it and check the results.")
    XCTAssertEqual(
      Clean.basic("I think I need like a better system."), "I think I need a better system.")
    XCTAssertEqual(Clean.basic("I would like a better system."), "I would like a better system.")
    XCTAssertEqual(Clean.basic("Go ahead, please."), "Go ahead, please.")
    XCTAssertEqual(
      Clean.basic("We met Anne and. Alice went home."), "We met Anne and. Alice went home.")
    XCTAssertEqual(Clean.basic("What is the"), "What is the")
  }

  func testPauseInsideAClause() {
    for (raw, expected) in [
      ("I tried, but. If it fails, stop.", "I tried, but if it fails, stop."),
      ("It worked but. The delay was long.", "It worked but the delay was long."),
      ("Pause and then. We'll resume.", "Pause and then we'll resume."),
      ("Please wait and then. Let's try it.", "Please wait and then let's try it."),
      ("Ensure that. Any changes are reviewed.", "Ensure that any changes are reviewed."),
      ("Please don't stop. Until we finish.", "Please don't stop until we finish."),
      ("Do not stop. Until I say so.", "Do not stop until I say so."),
      ("It’s it’s already done.", "It’s already done."),
      ("I think it's it's ready.", "I think it's ready."),
      (
        "What we're going to do is we're going to review plans.",
        "What we're going to do is review plans."
      ),
      (
        "What I'm going to do is I'm going to check again.",
        "What I'm going to do is check again."
      ),
    ] {
      XCTAssertEqual(Clean.basic(raw), expected)
      XCTAssertEqual(Clean.basic(expected), expected)
    }
  }

  func testKeepIntentionalBoundaries() {
    for text in [
      "I agree with that. Any questions?", "I need to stop. Until next time!",
      "Every now and then. We'll decide later.", "Read the word but. Then stop.",
      "What we're going to do is they're going to review plans.",
      "What we're going to do is we're not going to publish.",
      "It’s fine. It’s already done.", "Please do not stop.\nUntil further notice.",
      "I saw the sign “Wait and then. Let's go.”", "Don't stop. Until tomorrow!",
    ] { XCTAssertEqual(Clean.basic(text), text) }
  }

  func testFinalSentenceAndCorrection() {
    XCTAssertEqual(Clean.basic("Can you check? Let me know"), "Can you check? Let me know.")
    XCTAssertEqual(Clean.basic("It works. can you confirm"), "It works. Can you confirm?")
    XCTAssertEqual(Clean.basic("It costs 2.50. is that right"), "It costs 2.50. Is that right?")
    XCTAssertEqual(Clean.basic("Book Friday, I mean, Monday."), "Book Monday.")
    XCTAssertEqual(Clean.basic("Meet Friday, sorry, Tuesday."), "Meet Tuesday.")
    XCTAssertEqual(Clean.basic("Friday, I mean, next week."), "Friday, I mean, next week.")
    XCTAssertEqual(Clean.basic("Send 20, I mean, 30 copies."), "Send 20, I mean, 30 copies.")
  }

  func testGuardRejectsSwappedNegationScope() {
    XCTAssertFalse(
      Clean.safe("Do send it but do not save it.", for: "Do not send it but do save it."))
    XCTAssertFalse(Clean.safe("We should not stop.", for: "We should not stop taking it."))
    XCTAssertTrue(Clean.safe("Do not send it.", for: "Do not, um, send it."))
  }

  func testQuestionsAndInstructions() {
    for (input, output) in [
      ("do not share this note", "Do not share this note."),
      ("have a good day", "Have a good day."),
      ("do the dishes before lunch", "Do the dishes before lunch."),
      ("could you send this today.", "Could you send this today?"),
      ("Can you check this. I can wait.", "Can you check this? I can wait."),
      ("Do you want the file", "Do you want the file?"),
      ("Can you believe it!", "Can you believe it!"),
      ("Could you confirm version 1.2 today.", "Could you confirm version 1.2 today?"),
      ("Please confirm. Do not send yet", "Please confirm. Do not send yet."),
      ("Have you tested it", "Have you tested it?"),
      ("Have the guests arrived yet.", "Have the guests arrived yet?"),
      ("Have the forms signed today.", "Have the forms signed today."),
      ("Have Dr. Lane call tomorrow", "Have Dr. Lane call tomorrow."),
      ("Would you ask K. L. Rivera to send it.", "Would you ask K. L. Rivera to send it?"),
      ("Can you come by at 4 p.m.", "Can you come by at 4 p.m.?"),
      ("Is this version 2.3.1.", "Is this version 2.3.1?"),
    ] { XCTAssertEqual(Clean.basic(input), output) }
  }

  func testPunctuation() {
    XCTAssertEqual(Clean.basic("can you send it today"), "Can you send it today?")
    XCTAssertEqual(
      Clean.basic("meeting open parentheses optional close parentheses"), "Meeting (optional)")
    XCTAssertEqual(Clean.basic("i can do that. please send it."), "I can do that. Please send it.")
    XCTAssertEqual(Clean.basic("send the invoice for fifty dollars"), "Send the invoice for $50.")
    XCTAssertEqual(
      Clean.basic("We should meet on Friday, I mean Monday."), "We should meet on Monday.")
  }

  func testList() {
    let sample = "Bring these items. First, the notes. Second, a pen. Third, a folder."
    let result = Clean.basic(sample)
    XCTAssertEqual(result, "Bring these items:\n1. The notes.\n2. A pen.\n3. A folder.")
    XCTAssertEqual(Clean.basic(result), result)
    XCTAssertEqual(
      Clean.basic("First, I was tired. Then I rested."), "First, I was tired. Then I rested.")
  }

  func testProtectMultipleSpansAcrossRepairs() {
    let input =
      "Um, put 🗂️ in client_id and then. We'll check https://example.org/docs and “it's it's” with QA."
    let expected =
      "Put 🗂️ in client_id and then we'll check https://example.org/docs and “it's it's” with QA."
    XCTAssertEqual(Clean.basic(input), expected)
    XCTAssertEqual(Clean.basic(expected), expected)
    XCTAssertEqual(Clean.basic("API/HTTP"), "API/HTTP")
  }

  func testLiterals() {
    for value in [
      "https://example.org/um", "git checkout -b feature", "set HTTPStatus to 413", "foo_bar",
      "iPhone", "Call um@example.com.", "Use the word “um” here.", "I said \u{22}uh\u{22}.",
    ] {
      XCTAssertEqual(Clean.basic(value), value)
    }
  }

  func testNoAccidentalCommandsOrPartialAmounts() {
    for value in [
      "Start a new paragraph after this line.", "Keep that that matters.",
      "This should cost $50 dollars.", "The estimate was 1,500 dollars.",
      "My budget is twenty-five dollars.", "A negative five dollars.", "I mean, thank you.",
      "The UM campus is large.", "Use this URL: https://a.example/um.",
    ] { XCTAssertEqual(Clean.basic(value), value) }
    XCTAssertEqual(
      Clean.basic("Um, email foo@example.com, uh, next week."), "Email foo@example.com next week.")
    XCTAssertEqual(Clean.basic("Um, use isReady and client_id."), "Use isReady and client_id.")
  }

  func testGuardRejectsIdentifierAndNegationChanges() {
    for pair in [
      (
        "Contact service@example.com about the current state of the new queue.",
        "Contact service@example.net about the current state of the new queue."
      ),
      ("Keep the API key in clientID.", "Keep the API key in clientid."),
      ("I cannot meet the team on Monday.", "I can meet the team on Monday."),
      (
        "I want this sent over to the client today only if approval is final.",
        "I want this sent over to the client today if approval is final."
      ),
      (
        "Dispense 25mg after every meal for the next two weeks.",
        "Dispense 25g after every meal for the next two weeks."
      ),
    ] { XCTAssertFalse(Clean.safe(pair.1, for: pair.0), pair.0) }
  }

  func testGuardProtectsFacts() {
    for pair in [
      (
        "Give the patient 50 mg by mouth once daily.",
        "Give the patient 50 mcg by mouth once daily."
      ),
      ("The risk may be over 20% this month.", "The risk is over 20% this month."),
      (
        "Bring all of the twelve files tomorrow morning.",
        "Bring all of the twenty files tomorrow morning."
      ),
      ("Plan for a change of -12.5% next quarter.", "Plan for a change of 12.5% next quarter."),
      (
        "Please move the code to foo_bar and run it now.",
        "Please move the code to foo-baz and run it now."
      ),
      ("Do not send it to Alice tomorrow morning.", "Do not send it to Bob tomorrow morning."),
      ("Please send the test data.", "Please send the test data. Done!"),
      ("I can come by tomorrow.", "I can come by tomorrow, allegedly."),
    ] {
      XCTAssertFalse(Clean.safe(pair.1, for: pair.0), pair.0)
    }
    XCTAssertTrue(Clean.safe("Push the test today.", for: "Um, push the test today."))
    XCTAssertTrue(Clean.safe("Do not use 50 mg.", for: "Don't use 50 mg."))
  }
}
