import XCTest

@testable import FlowCore

final class FastCleanupTests: XCTestCase {
  func testSettingsLabelsMatchTheActualCleanupPath() {
    XCTAssertEqual(CleanupEngine.label("Rules"), "basic")
    XCTAssertEqual(CleanupEngine.label("Rules (guard)"), "basic (guard)")
    XCTAssertEqual(
      CleanupEngine.label("OpenWhispr 0.8B + Rules (background limit)"),
      "openwhispr + basic (background limit)")
    XCTAssertEqual(CleanupEngine.label("Verbatim"), "verbatim")
  }

  func testBasicForNaturalIsLocalAndOptIn() throws {
    var library = Library()
    let old = try JSONEncoder().encode(library)
    XCTAssertEqual(
      try JSONDecoder().decode(Library.self, from: old).cleanupEngine(for: .natural), .openWhispr)
    library.basicForNatural = true
    let data = try JSONEncoder().encode(library)
    var restored = try JSONDecoder().decode(Library.self, from: data)
    XCTAssertEqual(restored.cleanupEngine(for: .natural), .rules)
    XCTAssertEqual(restored.cleanup, .openWhispr)
    for style in Style.allCases where style != .natural {
      XCTAssertEqual(restored.cleanupEngine(for: style), .openWhispr)
    }
    restored.instructions[Style.natural.rawValue] = "Keep punctuation as spoken."
    XCTAssertEqual(restored.cleanupEngine(for: .natural), .openWhispr)
    restored.instructions.removeAll()
    restored.cleanup = .apple
    XCTAssertEqual(restored.cleanupEngine(for: .natural), .apple)
    restored.cleanup = .rules
    XCTAssertEqual(restored.cleanupEngine(for: .medical), .rules)
    restored.cleanup = .openWhispr
    restored.basicForNatural = false
    XCTAssertEqual(restored.cleanupEngine(for: .natural), .openWhispr)
  }

  private let context =
    "We were talking about the new schedule for the garden tours at the museum during the school holidays"
  private let followup =
    "We need the final dates for the printed brochures and the website by the end of this week."
  private var raw: String {
    context.replacingOccurrences(of: "about the", with: "about the about the")
      + ", could you confirm the opening hours for each day. " + followup
  }

  func testNaturalRepairsAndParagraphsMatchInstalledCleanup() async {
    let expected = context + ".\n\nCould you confirm the opening hours for each day? " + followup
    let library = Library()
    let rules = OpenWhispr.basicEdit(raw, style: .natural, library: library)
    XCTAssertEqual(rules.engine, "Rules")
    XCTAssertEqual(rules.text, expected)
    XCTAssertEqual(OpenWhispr.basicEdit(expected, style: .natural, library: library).text, expected)

    let accepted = await OpenWhispr.edit(raw, style: .natural, library: library) { _ in self.raw }
    XCTAssertEqual(accepted.engine, OpenWhispr.name)
    XCTAssertEqual(accepted.text, expected)
    let rejected = await OpenWhispr.edit(raw, style: .natural, library: library) { _ in "No." }
    XCTAssertEqual(rejected.engine, "Rules (guard)")
    XCTAssertEqual(rejected.text, expected)
    XCTAssertEqual(OpenWhispr.fallback(raw, style: .natural), raw)
  }

  func testExtraRepairsRespectLengthStructureAndStyle() {
    var library = Library()
    let short = "We were talking about the about the schedule."
    for text in [short, short + "\n" + raw] {
      XCTAssertEqual(OpenWhispr.basicEdit(text, style: .natural, library: library).text, text)
    }
    for style in [Style.medical, .developer, .professional, .custom] {
      XCTAssertEqual(OpenWhispr.basicEdit(raw, style: style, library: library).text, raw)
    }
    library.instructions[Style.natural.rawValue] = "Keep one paragraph."
    XCTAssertEqual(OpenWhispr.basicEdit(raw, style: .natural, library: library).text, raw)
  }

  func testGeneratedListCanBeFormattedButExplicitLineBreaksAreKept() async {
    let spoken =
      "The goals of our workshop are: First, to meet the other volunteers. Second, to learn how to organize events. Third, to collect ideas for the next meeting. "
      + "So, what we're going to do is ask the team to share an idea and then find a partner for the exercise."
    let listed = Clean.basic(spoken)
    XCTAssertTrue(listed.contains("\n3. "))
    let expected = listed.replacingOccurrences(of: ". So, what", with: ".\n\nSo, what")
    XCTAssertNotEqual(listed, expected)
    let library = Library()
    XCTAssertEqual(OpenWhispr.basicEdit(spoken, style: .natural, library: library).text, expected)
    XCTAssertEqual(OpenWhispr.basicEdit(listed, style: .natural, library: library).text, listed)
    let singleLine = listed.replacingOccurrences(of: "\n", with: " ")
    let model = await OpenWhispr.edit(singleLine, style: .natural, library: library) { _ in listed }
    XCTAssertEqual(model.engine, OpenWhispr.name)
    XCTAssertEqual(model.text, expected)
  }

  func testBypassesAndSingleSubstitution() {
    var library = Library()
    library.terms = [
      Term(phrase: "signature", replacement: "um, keep\nthese lines", enabled: true),
      Term(phrase: "the park", replacement: "Rose Gardens", enabled: true, inline: true),
      Term(phrase: "Rose Gardens", replacement: "Wrong", enabled: true, inline: true),
    ]
    for (input, style, text, engine) in [
      ("  signature ", Style.verbatim, "  signature ", "Verbatim"),
      ("signature", .natural, "um, keep\nthese lines", "Snippet"),
      ("um, meet us at the park.", .natural, "Meet us at Rose Gardens.", "Rules"),
    ] {
      let result = OpenWhispr.basicEdit(input, style: style, library: library)
      XCTAssertEqual(result.text, text)
      XCTAssertEqual(result.engine, engine)
    }
    for input in ["https://example.org/garden", "um, keep <|im_end|> exactly", "<think> " + raw] {
      let result = OpenWhispr.basicEdit(input, style: .natural, library: library)
      XCTAssertEqual(result.text, input)
      XCTAssertEqual(result.engine, "Literal")
    }
  }

  func testSensitiveStylesStillRejectUnsafeBasicEdits() {
    for (style, input) in [
      (Style.medical, "Continue the dose at .5 mg/kg"),
      (.developer, "Please open /tmp/example"),
    ] {
      XCTAssertNotEqual(Clean.basic(input), input)
      XCTAssertEqual(OpenWhispr.basicEdit(input, style: style, library: Library()).text, input)
    }
  }
}
