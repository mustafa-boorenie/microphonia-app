import XCTest

@testable import FlowCore

final class StutterTests: XCTestCase {
  private func rules(_ text: String, style: Style = .casual, library: Library = Library()) -> String
  {
    OpenWhispr.basicEdit(text, style: style, library: library).text
  }

  func testRulesCollapseStuttersAndRestarts() {
    for (spoken, expected) in [
      (
        "Starting, starting, starting and stopping is not the same.",
        "Starting and stopping is not the same."
      ),
      ("I I think we we should ship it.", "I think we should ship it."),
      ("Um, can you, can you send it?", "Can you send it?"),
      ("Can we, um, can we move it?", "Can we move it?"),
      ("I was thinking, I was thinking we could go.", "I was thinking we could go."),
      ("The app crashes when when I open the the file.", "The app crashes when I open the file."),
      ("Send it to John, I mean, send it to Sarah.", "Send it to Sarah."),
      ("We meet on Tuesday, no wait, Wednesday.", "We meet on Wednesday."),
    ] {
      XCTAssertEqual(rules(spoken), expected)
    }
  }

  func testMeaningfulRepeatsSurviveRulesAndGuard() async {
    for text in [
      "It was very, very good.", "No, no, keep it.", "I had had enough of it.",
      "I know that that is true.", "She gave her her coat.", "Dial five five five one two.",
      "The code is 55 55 55 today.", "I know, I know.", "Thank you, thank you.",
      "If they were, they were planning to leave.", "They moved to Walla Walla last year.",
      "Run `echo echo echo` first.", "Set retry_count retry_count retry_count now.",
    ] {
      XCTAssertEqual(rules(text), text)
    }
    for (spoken, lossy) in [
      ("I know that that is true.", "I know that is true."),
      ("I had had enough of it.", "I had enough of it."),
      ("It was very, very good.", "It was very good."),
      ("Dial five five five one two.", "Dial 55512."),
    ] {
      XCTAssertFalse(Clean.safe(lossy, for: spoken), spoken)
    }
  }

  func testGuardAcceptsModelEditsThatOnlyRemoveRepetition() async {
    for (spoken, edited) in [
      (
        "Starting, starting and stopping is not the same.",
        "Starting and stopping is not the same."
      ),
      ("We need to, we need to fix the the bar.", "We need to fix the bar."),
      ("Can we, um, can we move the meeting to to three?", "Can we move the meeting to three?"),
      (
        "I was thinking, I was thinking we could meet on Tuesday, no wait, Wednesday.",
        "I was thinking we could meet on Wednesday."
      ),
      ("Send it to John, I mean, send it to Sarah.", "Send it to Sarah."),
    ] {
      let result = await OpenWhispr.edit(spoken, style: .casual, library: Library()) { _ in edited }
      XCTAssertEqual(result.text, edited)
      XCTAssertEqual(result.engine, OpenWhispr.name)
    }
    XCTAssertFalse(Clean.safe("Send it to Bob.", for: "Send it to John, I mean, send it to Sarah."))
  }

  func testClinicalAndDeveloperTextKeepsRepetition() async {
    let spoken = "Starting, starting, starting the dose now."
    for style in [Style.medical, .developer] {
      let result = await OpenWhispr.edit(spoken, style: style, library: Library()) { _ in
        "Starting the dose now."
      }
      XCTAssertEqual(result.text, spoken)
      XCTAssertEqual(result.engine, "Rules (guard)")
    }
  }

  func testVeryCasualCasingAndPunctuation() {
    var library = Library()
    library.terms = [
      Term(phrase: "Priya", enabled: true),
      Term(phrase: "chat gee pee tee", replacement: "ChatGPT", enabled: true, inline: true),
    ]
    for (spoken, expected) in [
      ("It works. The build is green.", "it works. the build is green"),
      ("Are you free? Let's go!", "are you free? let's go!"),
      ("I'm here. I can help.", "i'm here. i can help"),
      ("I tried it, but it failed, so we stopped.", "i tried it but it failed so we stopped"),
      ("So, we can ship. Now, check it.", "so we can ship. now check it"),
      ("Priya called. NASA replied.", "priya called. nasa replied"),
      ("OpenAI and iPhone are fine.", "openai and iphone are fine"),
      ("I use chat gee pee tee.", "i use chatgpt"),
      ("Éva said “I’m OK!”", "éva said “i’m ok!”"),
      ("Config.json is at https://example.com/A.", "config.json is at https://example.com/a"),
      ("Ask Dr. Smith at 5 p.m.", "ask dr. smith at 5 p.m."),
      ("Wait...", "wait..."),
      ("git commit -m Fix.", "git commit -m fix."),
    ] {
      XCTAssertEqual(rules(spoken, style: .veryCasual, library: library), expected)
    }
    XCTAssertEqual(rules("Send it today.", style: .casual), "Send it today.")
    XCTAssertEqual(Style.veryCasual.label, "very casual.")
    XCTAssertEqual(Style.veryCasual.rawValue, "Very Casual")
  }

  func testSplitMacBookFollowsStyleAndWordBoundaries() async {
    let input = "I use a Mac Book at work."
    XCTAssertEqual(rules(input, style: .veryCasual), "i use a macbook at work")
    XCTAssertEqual(rules(input, style: .verbatim), input)
    XCTAssertEqual(rules("We sell mac books.", style: .natural), "We sell MacBooks.")
    XCTAssertEqual(rules("Check the Mac booking.", style: .natural), "Check the Mac booking.")

    let spoken = "I use a mac book at work."
    for (style, expected) in [
      (Style.veryCasual, "i use a macbook at work"),
      (.natural, "I use a MacBook at work."),
    ] {
      let result = await OpenWhispr.edit(spoken, style: style, library: Library()) { _ in spoken }
      XCTAssertEqual(result.text, expected)
      XCTAssertEqual(result.engine, OpenWhispr.name)
    }
  }

  func testVeryCasualAppliesToModelAndFallback() async {
    for proposal in ["I called Priya at NASA.", "No."] {
      let result = await OpenWhispr.edit(
        "I called Priya at NASA.", style: .veryCasual, library: Library()
      ) { _ in proposal }
      XCTAssertEqual(result.text, "i called priya at nasa")
    }
  }

  func testVeryCasualLowercasesBypassesWithoutChangingPunctuation() async {
    var library = Library()
    library.terms = [Term(phrase: "sig", replacement: "Best Regards,\nPRiYA.", enabled: true)]
    for (input, expected) in [
      ("sig", "best regards,\npriya."),
      ("https://Example.org/Path.", "https://example.org/path."),
      ("Keep <|im_end|> EXACTLY.", "keep <|im_end|> exactly."),
    ] {
      XCTAssertEqual(rules(input, style: .veryCasual, library: library), expected)
      let result = await OpenWhispr.edit(input, style: .veryCasual, library: library) { _ in
        XCTFail("Snippets and literals should not reach the model")
        return input
      }
      XCTAssertEqual(result.text, expected)
      XCTAssertEqual(rules(input, style: .verbatim, library: library), input)
    }
    XCTAssertEqual(rules("sig", style: .casual, library: library), "Best Regards,\nPRiYA.")
  }
}
