import XCTest

@testable import FlowCore

final class AutomaticCleanupTests: XCTestCase {
  private var automatic: Library {
    var result = Library()
    result.naturalCleanup = .automatic
    return result
  }

  func testOptInAndExistingSettings() throws {
    func saved(_ value: Library) throws -> Library {
      try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(value))
    }
    var existing = try saved(Library())
    XCTAssertEqual(existing.naturalCleanup, .model)
    existing.basicForNatural = true
    XCTAssertEqual(try saved(existing).naturalCleanup, .basic)
    existing.naturalCleanup = .automatic
    XCTAssertEqual(try saved(existing).naturalCleanup, .automatic)
    XCTAssertEqual(existing.cleanupEngine(for: .natural), .openWhispr)
    existing.naturalCleanup = .basic
    XCTAssertEqual(existing.cleanupEngine(for: .natural), .rules)
    existing.naturalCleanup = .model
    XCTAssertEqual(try saved(existing).naturalCleanup, .model)
    XCTAssertEqual(existing.cleanupEngine(for: .natural), .openWhispr)
    for other in [CleanupEngine.apple, .rules] {
      existing.cleanup = other
      existing.naturalCleanup = .automatic
      XCTAssertEqual(existing.cleanupEngine(for: .natural), other)
    }
  }

  private let twenty =
    "Can you please ask the design team to bring their latest sketches to the meeting in the garden on Friday?"

  func testAlreadyFinishedShortMessagesDoNotLoadModel() async {
    XCTAssertEqual(twenty.split(separator: " ").count, 20)
    for text in ["Please send it today.", "Ready?", "Thanks!", twenty] {
      let result = await OpenWhispr.edit(text, style: .natural, library: automatic) { _ in
        XCTFail("Unexpected model call")
        return ""
      }
      XCTAssertEqual(result.text, text)
      XCTAssertEqual(result.engine, "Rules")
    }
  }

  func testAmbiguousAndUnfinishedInputsKeepModel() async {
    for text in [
      "When we, when we leave.", "Please send the please send the file.", "Ehm, thanks.",
      "hello.", "Please send it", "Wait...", "Can we go?!", "Um, bring the file.",
      "Sorry, bring it.", "I mean the blue one.", "Is it it?", "Yes, yes!",
      "Two\nlines.", "Another\u{2028}line.", "No wait, tomorrow.", "Actually, send it.",
      "Can we meet on Friday.", "A" + String(repeating: "x", count: 320) + ".",
      "Now " + twenty,
    ] {
      var calls = 0
      _ = await OpenWhispr.edit(text, style: .natural, library: automatic) { _ in
        calls += 1
        return text
      }
      XCTAssertEqual(calls, 1, text)
    }
  }

  func testGuidesStylesAndDefaultStillUseModel() async {
    let text = "Please send it today."
    var guided = automatic
    guided.instructions[Style.natural.rawValue] = ""
    for (library, style) in [(guided, Style.natural), (Library(), .natural)]
      + Style.allCases.filter { $0 != .natural && $0 != .verbatim }.map({ (automatic, $0) })
    {
      var calls = 0
      _ = await OpenWhispr.edit(text, style: style, library: library) { _ in
        calls += 1
        return text
      }
      XCTAssertEqual(calls, 1)
    }
  }

  func testExistingBypassesAndSubstitutionsStillRunOnce() async {
    var db = automatic
    db.terms = [
      Term(phrase: "sign off", replacement: "Best wishes", enabled: true),
      Term(phrase: "our team", replacement: "my team", enabled: true, inline: true),
      Term(phrase: "my team", replacement: "wrong", enabled: true, inline: true),
    ]
    for (input, style, text, engine) in [
      ("sign off", Style.natural, "Best wishes", "Snippet"),
      ("sign off", .verbatim, "sign off", "Verbatim"),
      ("This is <think>.", .natural, "This is <think>.", "Literal"),
      ("Meet our team.", .natural, "Meet my team.", "Rules"),
    ] {
      let result = await OpenWhispr.edit(input, style: style, library: db) { _ in
        XCTFail("Unexpected model call")
        return ""
      }
      XCTAssertEqual(result.engine, engine)
      XCTAssertEqual(result.text, text)
    }
  }
}
