import XCTest

@testable import FlowCore

final class RestartTests: XCTestCase {
  private func check(
    _ input: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    let result = SpeechRepairs.apply(input)
    XCTAssertEqual(result, expected, file: file, line: line)
    XCTAssertEqual(SpeechRepairs.apply(result), result, file: file, line: line)
  }

  func testSameSubjectAndVerbBeforeAnUnfinishedObject() {
    check("It needs the, it needs the wide strap.", "It needs the wide strap.")
    check("We want an we want an extra chair.", "We want an extra chair.")
    check(
      "She plans to take the, she plans to take the earlier train.",
      "She plans to take the earlier train.")
    check("If he wants to, if he wants to stay, he can.", "If he wants to stay, he can.")
    for text in [
      "She wants the first half, she wants the last half too.",
      "It needs the special needs assessment.", "She needs the, he needs the blue one.",
      "It needs the, it wants the wide strap.", "She wants to, she might want to stay.",
      "He plans to stay, he plans to help.", "It needs the. It needs the next size.",
      "She needs a, she needs a and b.", "He wants to, he wants to, but he can't.",
    ] { check(text, text) }
  }

  func testRestartBeforeAnAlternativeQuestion() {
    check(
      "Should we reserve seats, like Or can we pay at the door?",
      "Should we reserve seats, or can we pay at the door?")
    check(
      "Can I bring a friend, like Or is there a limit?",
      "Can I bring a friend, or is there a limit?")
    for text in [
      "Can I bring a friend, like Oliver or his sister?",
      "You can follow, like or share the announcement.",
      "Should I comment, like or can I just watch?",
      "Would you prefer tea, or is there another option?",
      "Keep the line “Can we walk, like Or should we drive?”",
      "We were wondering, like Or can we pay tomorrow.",
    ] { check(text, text) }
  }

  func testPossessiveRestartBeforeADirectObject() {
    check(
      "Ask each student to bring its their own pencil.",
      "Ask each student to bring their own pencil.")
    check("We want to submit its our proposal.", "We want to submit our proposal.")
    for text in [
      "Ask her to check its their turn.", "We need to know if its their house.",
      "He wants to show her his painting.", "He wants to give them their keys.",
      "Ask them to provide its serial number.", "They want to share its, their and our results.",
      "She asked them to bring its THEIR own pencil.", "Ask them to bring its\ntheir own pencil.",
      "They asked us to type 'its their coat.'", "We have to enter its their ID.",
    ] { check(text, text) }
  }

  func testKeepsAmbiguousClauseBreaks() {
    for text in [
      "The bags can be packed quickly and the washing done. And more towels can be ordered.",
      "The note can be printed easily and the invitation sent. And other cards can be kept.",
      "The room can be cleaned quickly and the table set. And smaller tables can be used.",
      "The door can be painted safely and the walls cleaned. And new tiles can be laid.",
    ] { check(text, text) }
  }

  func testDefaultLongNaturalOnly() async {
    let lead = "The organizers have already arranged for everyone to meet at the park by the lake. "
    let short = "Should we pack food, like Or can we buy lunch?"
    let raw = lead + short
    let expected = lead + "Should we pack food, or can we buy lunch?"
    let library = Library()
    XCTAssertEqual(OpenWhispr.basicEdit(raw, style: .natural, library: library).text, expected)
    let accepted = await OpenWhispr.edit(raw, style: .natural, library: library) { _ in raw }
    XCTAssertEqual(accepted.text, expected)
    XCTAssertEqual(OpenWhispr.basicEdit(expected, style: .natural, library: library).text, expected)
    XCTAssertEqual(OpenWhispr.basicEdit(short, style: .natural, library: library).text, short)
    for style in [Style.developer, .medical, .professional, .verbatim] {
      XCTAssertEqual(OpenWhispr.basicEdit(raw, style: style, library: library).text, raw)
    }
    var custom = library
    custom.instructions[Style.natural.rawValue] = "Preserve pauses."
    XCTAssertEqual(OpenWhispr.basicEdit(raw, style: .natural, library: custom).text, raw)
  }
}
