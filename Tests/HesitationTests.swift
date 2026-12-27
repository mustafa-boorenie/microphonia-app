import XCTest

@testable import FlowCore

final class HesitationTests: XCTestCase {
  func testAmbiguousQuantityIsNotSilentlyJoinedOrReinterpreted() async {
    for (spoken, changed) in [
      ("Bring thirty, uh, thirty-five chairs.", "Bring thirty thirty-five chairs."),
      ("We need one hundred um twenty samples.", "We need one hundred twenty samples."),
      ("Reduce it to 4, erm, 5 mg.", "Reduce it to 4 5 mg."),
      ("It was 3.5, uh, .5 milligrams.", "It was 3.5 .5 milligrams."),
      ("Send ten um, uh, eleven copies.", "Send ten eleven copies."),
      ("We need one hundred, you know, twenty samples.", "We need one hundred twenty samples."),
      ("We need one hundred, um, and twenty chairs.", "We need one hundred and twenty chairs."),
    ] {
      XCTAssertEqual(Clean.basic(spoken), spoken)
      XCTAssertFalse(Clean.safe(changed, for: spoken))
      let result = await OpenWhispr.edit(spoken, style: .natural, library: Library()) { _ in changed
      }
      XCTAssertEqual(result.text, spoken)
    }
    XCTAssertEqual(Clean.basic("We need, um, ten chairs."), "We need ten chairs.")
    XCTAssertEqual(Clean.basic("Send ten, uh, messages."), "Send ten messages.")
    XCTAssertTrue(Clean.safe("We need ten chairs.", for: "We need, um, ten chairs."))
  }

  func testEstimateIsNotAnExactQuantity() async {
    for (spoken, changed) in [
      ("We need like an hour.", "We need an hour."),
      ("Give me like a week.", "Give me a week."),
      ("We need like a dozen samples.", "We need a dozen samples."),
      ("Add like a hundred rows.", "Add a hundred rows."),
      ("We need like a few minutes.", "We need a few minutes."),
      ("I need like a 5 mg dose.", "I need a 5 mg dose."),
      ("We need, like, a $40 budget.", "We need a $40 budget."),
      ("We need like a 20-minute break.", "We need a 20-minute break."),
      ("I need like a one-hour break.", "I need a one-hour break."),
      ("We need like a third of the building.", "We need a third of the building."),
      ("The patient took, like, 5 mg yesterday.", "The patient took 5 mg yesterday."),
      ("I like the idea but we need like a month.", "I like the idea but we need a month."),
      ("I like the room and it fits like 20 people.", "I like the room and it fits 20 people."),
    ] {
      XCTAssertEqual(Clean.basic(spoken), spoken)
      XCTAssertFalse(Clean.safe(changed, for: spoken))
      let result = await OpenWhispr.edit(spoken, style: .natural, library: Library()) { _ in changed
      }
      XCTAssertEqual(result.text, spoken)
    }
    XCTAssertTrue(Clean.safe("We need like an hour.", for: "Um, we need like an hour."))
    XCTAssertEqual(Clean.basic("I need, like, a new phone."), "I need a new phone.")
  }

  func testLeadingDecimalsRemainPartOfTheAmount() async {
    for amount in [".5", "+.5", "-.5", "−.5", ".05"] {
      let spoken = "They gave me, like, \(amount) mg."
      let unsafe = spoken.replacingOccurrences(of: amount, with: "5")
      XCTAssertEqual(Clean.basic(spoken), spoken)
      XCTAssertFalse(Clean.safe(unsafe, for: spoken))
      XCTAssertFalse(Clean.safe(spoken, for: unsafe))
      let result = await OpenWhispr.edit(spoken, style: .natural, library: Library()) { _ in unsafe
      }
      XCTAssertEqual(result.text, spoken)
    }
    XCTAssertEqual(Clean.basic("Use, .5 ml."), "Use, .5 ml.")
    XCTAssertEqual(Clean.basic("Please call, ."), "Please call.")
    XCTAssertFalse(Clean.safe("A reading of .5.", for: "A reading of -.5."))
  }

  func testLikeCanBeAnActionOrAComparison() {
    for text in [
      "Subscribe, like, and share the video.", "You can watch, like, or comment.",
      "Please follow, like, share and subscribe.", "Make a copy, like,\nthe first one.",
      "Please watch, like, then subscribe.",
      "Would you like the second one?", "We would like to compare the reports.",
    ] { XCTAssertEqual(Clean.basic(text), text) }
    XCTAssertFalse(
      Clean.safe("Subscribe and share the video.", for: "Subscribe, like, and share the video."))
  }

  private let context =
    "Our team met at the library last week to discuss the new calendar for the volunteers. "

  private func check(_ spoken: String, _ expected: String) async {
    let input = context + spoken
    let target = context + expected
    let library = Library()
    XCTAssertEqual(OpenWhispr.basicEdit(input, style: .natural, library: library).text, target)
    let modeled = await OpenWhispr.edit(input, style: .natural, library: library) { _ in input }
    XCTAssertEqual(modeled.text, target)
    XCTAssertEqual(OpenWhispr.basicEdit(target, style: .natural, library: library).text, target)
  }

  func testConversationalFillersBeforeActions() async {
    for (spoken, expected) in [
      ("How do you like identify the problem?", "How do you identify the problem?"),
      ("Where can we like find the old notes?", "Where can we find the old notes?"),
      ("We should like check the schedule.", "We should check the schedule."),
      (
        "I was wondering if we could like move the deadline.",
        "I was wondering if we could move the deadline."
      ),
      ("We need to like change the layout.", "We need to change the layout."),
      ("Yeah, I mean, we can still make it.", "Yeah, we can still make it."),
      ("I was I was hoping to call the office.", "I was hoping to call the office."),
      ("We were, we were going to move it.", "We were going to move it."),
    ] { await check(spoken, expected) }
  }

  func testNoGuessingAboutAmbiguousFillers() async {
    for text in [
      "How do you like working from home?", "How do you like the new schedule?",
      "Do you like taking the bus?", "We need to like the page before we can comment.",
      "We should like to see the documents.", "I was wondering if we could like the post.",
      "She was late, I mean, she was delayed.", "What I mean, I think, is clear.",
      "We were there, we were helping.", "I was, I was, and I still am.",
      "If they were, they were planning to leave.",
      "Whoever they were, they were hoping to help.",
      "You might like change a little more than I do.",
      "Why do you like change this much?",
      "We should like change the way they do.",
      "The exact wording is “We need to like change the layout.”",
      "I would like to go back and read more.",
    ] { await check(text, text) }
  }

  func testPrematureFullStopsInDependentPhrases() async {
    for (spoken, expected) in [
      ("It seems like. The light is broken.", "It seems like the light is broken."),
      ("It looks like. We need another chair.", "It looks like we need another chair."),
      ("I would. Love to see the report.", "I would love to see the report."),
    ] { await check(spoken, expected) }
    for text in [
      "That is what it looks like. The sample is ready.", "I would. Love is complicated.",
      "We were hoping to. May has the key.", "That is the word like. We use it often.",
      "He asked if I would. Love to hear your thoughts.",
      "Did you want to come? I was hoping to. Send the address, please.",
      "I would. Love to you and the kids.",
      "Did you want to come? I would. Love to hear your thoughts.",
      "We were hoping to. Check the address, please.",
    ] { await check(text, text) }
  }

  func testExtraRepairsStayInDefaultLongNatural() {
    let sentence = "How do you like identify the problem?"
    let full = context + sentence
    var library = Library()
    XCTAssertEqual(OpenWhispr.basicEdit(sentence, style: .natural, library: library).text, sentence)
    for style in [Style.professional, .verbatim, .medical, .developer] {
      XCTAssertEqual(OpenWhispr.basicEdit(full, style: style, library: library).text, full)
    }
    library.instructions[Style.natural.rawValue] = "Leave my hesitations alone."
    XCTAssertEqual(OpenWhispr.basicEdit(full, style: .natural, library: library).text, full)
  }
}
