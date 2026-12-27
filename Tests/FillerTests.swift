import XCTest

@testable import FlowCore

// The reported dictations. Proposals are what the bundled model returned for them.
final class CleanupRegressionTests: XCTestCase {
  private func edit(_ input: String, _ proposal: String, style: Style = .veryCasual) async -> (
    text: String, engine: String
  ) {
    await OpenWhispr.edit(input, style: style, library: Library()) { _ in proposal }
  }

  func testDiscourseLikeNoLongerCostsTheWholeEdit() async {
    let spoken =
      "Also, the cleanup is pretty inaccurate. Like, it's not logical. The things that I'd reset down to."
    let cleaned =
      "Also, the cleanup is pretty inaccurate. It's not logical. The things that I'd reset down to."
    let result = await edit(spoken, cleaned, style: .natural)
    XCTAssertEqual(result.text, cleaned)
    XCTAssertEqual(result.engine, OpenWhispr.name)
    XCTAssertEqual(
      OpenWhispr.basicEdit(spoken, style: .natural, library: Library()).text, cleaned)
  }

  func testFillerLikeIsRemovedAndMeaningfulLikeStays() {
    func basic(_ text: String) -> String { Clean.basic(text) }
    for (spoken, expected) in [
      ("I'm watching like something on screen.", "I'm watching something on screen."),
      ("Make a logo that sort of like, audio wave.", "Make a logo that sort of audio wave."),
      ("Like, it's late.", "It's late."),
      ("We can go, but like, not today.", "We can go, but not today."),
    ] {
      XCTAssertEqual(basic(spoken), expected)
    }
    for kept in [
      "I like how things are.", "It looks like something broke.",
      "It is kind of like a wave.", "Like, comment and subscribe.", "Like, 20 people came.",
      "Like I said, it works.",
    ] {
      XCTAssertEqual(basic(kept), kept)
    }
  }

  func testAnotherLikeDoesNotExcuseLosingAMeaningfulOne() {
    XCTAssertFalse(
      Clean.safe(
        "I how things are. I like the logo.", for: "I like how things are. I like the logo."))
  }

  func testRejectedSentenceKeepsTheRestOfTheEdit() async {
    let spoken = "I tried it twice but it still fails for Priya. Do not delete the draft."
    let result = await edit(
      spoken, "I tried it twice, but it still fails for Priya. Delete the draft.", style: .natural)
    XCTAssertEqual(
      result.text, "I tried it twice, but it still fails for Priya. Do not delete the draft.")
    XCTAssertEqual(result.engine, "OpenWhispr 0.8B + Rules (guard)")
    let changed = await edit(
      "Meet Sam at noon. Pay him 40 dollars.", "Meet Sam at noon. Pay him 50 dollars.",
      style: .medical)
    XCTAssertFalse(changed.text.contains("50"))
  }

  func testPausesNoLongerBreakSentences() async {
    let request = await edit("Could you please? Free some space.", "No.")
    XCTAssertEqual(request.text, "could you please free some space?")
    XCTAssertEqual(
      Clean.basic("We need to... Reminding the UI a bit more."),
      "We need to reminding the UI a bit more.")
    for kept in [
      "Could you please? Thank you.", "I spoke to... Harding the other day.", "Wait... The end.",
    ] {
      XCTAssertEqual(Clean.joinPauses(kept), kept)
    }
  }

  func testThinkingPausesDoNotEndSentences() {
    for (spoken, expected) in [
      ("We tried it. And it failed.", "We tried it, and it failed."),
      ("The page loads. But the list is empty.", "The page loads, but the list is empty."),
      ("Ship it today. So, we can rest.", "Ship it today, so we can rest."),
      ("We stopped. Because the disk was full.", "We stopped because the disk was full."),
      ("Send the. The report to me.", "Send the the report to me."),
      ("I just... can't find it.", "I just can't find it."),
    ] {
      XCTAssertEqual(Clean.joinPauses(spoken), expected)
    }
    for kept in [
      "It failed. And can you check the log?", "It failed. So what now?",
      "If it fails. And the light stays on.", "Bring pens, paper, etc. And a lamp.",
      "It works so far. So far so good.", "We left. Because it rained, we drove.",
      "I'd love to. Sam is busy.", "Choose plan A. And wait.",
    ] {
      XCTAssertEqual(Clean.joinPauses(kept), kept)
    }
  }

  func testCasualStylesSendThePlainContractAndBreakLongMessages() async {
    for style in [Style.natural, .casual, .veryCasual] {
      XCTAssertEqual(
        OpenWhispr.prompt("Hi", style: style, library: Library())?.contains("STYLE:"), false)
    }
    let long =
      "The recorder now starts quickly and the first words are no longer clipped when I hold the key. "
      + "Can you check why the second window stays open after the transfer has already finished?"
      + " The list of notes also needs a clearer heading so people can find the one they want."
    XCTAssertTrue(
      OpenWhispr.basicEdit(long, style: .veryCasual, library: Library()).text.contains("\n\n"))
  }
}

final class FillerTests: XCTestCase {
  private let lead =
    "We promised to leave the signed envelope with the caretaker at the main entrance before we close for the holidays. "

  private func check(
    _ raw: String, _ proposal: String, _ expected: String, style: Style = .natural,
    library: Library = Library()
  ) async {
    let input = lead + raw
    let result = await OpenWhispr.edit(input, style: style, library: library) { _ in
      self.lead.replacingOccurrences(of: "signed ", with: "") + proposal
    }
    let expectedEngine = expected == raw ? "Rules (guard)" : "OpenWhispr 0.8B + Rules (guard)"
    XCTAssertEqual(result.engine, expectedEngine)
    XCTAssertEqual(
      result.text, OpenWhispr.basicEdit(lead + expected, style: style, library: library).text)
  }

  func testOnlyRecoverConfirmedFillerDeletions() async {
    for (raw, edited) in [
      (
        "We can leave now or like, let's try another route.",
        "We can leave now or let's try another route."
      ),
      (
        "Like if you check the drawer, it should be there.",
        "If you check the drawer, it should be there."
      ),
      (
        "We can use it, like if there's any room left.",
        "We can use it, if there's any room left."
      ),
      (
        "You know, even though the weather changed, we made it.",
        "Even though the weather changed, we made it."
      ),
      (
        "We checked and like it is open this week.",
        "We checked and it is open this week."
      ),
    ] {
      await check(raw, edited, edited)
      await check(raw, raw, raw)
    }
  }

  func testLeaveOtherProposedDeletionsAlone() async {
    for raw in [
      "We would like to visit soon.", "They spent like twenty dollars.",
      "That seems like a good idea.", "I think it might take like an hour.",
      "This looks like it is broken.", "Like I said, it could take a while.",
      "You know where we parked.", "You know, I might still go.",
      "We do not like it at all.", "We have only just checked and like it is open.",
      "She said “We checked and like it is open.”", "Run `check and like it is open`.",
      "Read the config_file and like it is open.", "We checked and like it is open.\nNext line.",
    ] {
      let proposal = raw.replacingOccurrences(of: "like ", with: "", options: .caseInsensitive)
        .replacingOccurrences(of: "You know, ", with: "")
      await check(raw, proposal, raw)
    }
  }

  func testSkipShortAndAmbiguousDictations() async {
    let raw = "We went and checked and like it is open today."
    let edited = "We went and checked and it is open today."
    let short = await OpenWhispr.edit(raw, style: .natural, library: Library()) { _ in edited }
    XCTAssertEqual(short.text, raw)
    let repeated = raw + " " + raw
    await check(repeated, edited, repeated)
    let ambiguous = raw + " " + edited
    await check(ambiguous, edited, ambiguous)
  }

  func testRequiresLocalEvidenceAndDefaultNaturalStyle() async {
    let raw = "We checked and like it is open this week."
    let cleaned = "We checked and it is open this week."
    let imperative = "Like if you agree with the plan."
    await check(imperative, "If you agree with the plan.", imperative)
    await check(
      "Like if you agree, share if you disagree.", "If you agree, share if you disagree.",
      "Like if you agree, share if you disagree.")
    await check(raw, "We checked and it was open this week.", raw)
    for style in [Style.medical, .developer, .custom, .professional] {
      await check(raw, cleaned, raw, style: style)
    }
    var library = Library()
    library.instructions[Style.natural.rawValue] = "Preserve hesitations."
    await check(raw, cleaned, raw, library: library)
  }
}
