import XCTest

@testable import FlowCore

final class EmbeddedTests: XCTestCase {
  func testChoiceMigratesAndRoundTrips() throws {
    var db = Library()
    XCTAssertEqual(db.cleanup, .openWhispr)
    db.cleanupSelection = nil
    let old = try JSONEncoder().encode(db)
    let decoded = try JSONDecoder().decode(Library.self, from: old)
    XCTAssertEqual(decoded.cleanup, .apple)
    db.useAI = false
    XCTAssertEqual(db.cleanup, .rules)
    db.cleanup = .openWhispr
    XCTAssertEqual(
      try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(db)).cleanup, .openWhispr)
  }

  func testJargonRequiresExplicitOptInAndMatchesWords() {
    var db = Library()
    db.terms = [
      Term(phrase: "e g", replacement: "EG", enabled: true, inline: true),
      Term(phrase: "e g f r", replacement: "eGFR", enabled: true, inline: true),
      Term(phrase: "eGFR", replacement: "bad loop", enabled: true, inline: true),
      Term(phrase: "signature", replacement: "private expansion", enabled: true),
      Term(phrase: "c plus plus", replacement: "C++", enabled: true, inline: true),
      Term(phrase: "needle", replacement: "ignored", inline: true),
    ]
    XCTAssertEqual(
      db.substitute("Check E G F R, signature, needle and c plus plus."),
      "Check eGFR, signature, needle and C++.")
    XCTAssertEqual(db.substitute("signature"), "private expansion")
    XCTAssertEqual(db.substitute("the g test and some e g_xyz"), "the g test and some e g_xyz")
    XCTAssertFalse(db.speechVocabulary.contains("private expansion"))
    XCTAssertTrue(db.speechVocabulary.contains("eGFR"))
  }

  func testDifferentSpellingByStyle() async {
    var db = Library()
    db.terms = [
      Term(phrase: "e r", replacement: "ER", enabled: true, inline: true, scope: .medical),
      Term(
        phrase: "e r", replacement: "EntityRelationship", enabled: true, inline: true,
        scope: .developer),
      Term(phrase: "send it", replacement: "private snippet", enabled: true, scope: .medical),
    ]
    XCTAssertEqual(db.vocabulary(for: .medical), ["ER"])
    XCTAssertEqual(db.vocabulary(for: .developer), ["EntityRelationship"])
    XCTAssertEqual(db.vocabulary(for: .natural), [])
    XCTAssertNil(db.snippet("send it", style: .developer))
    XCTAssertEqual(db.snippet("send it", style: .medical), "private snippet")
    let output = await OpenWhispr.edit("Check e r", style: .medical, library: db) { prompt in
      XCTAssertTrue(prompt.contains("Check ER"))
      XCTAssertFalse(prompt.contains("EntityRelationship"))
      return "Check ER"
    }
    XCTAssertEqual(output.text, "Check ER")
    XCTAssertEqual(db.substitute("Check e r"), "Check e r")
  }

  func testProtectClinicalDecimalAndUnits() {
    for (raw, edited) in [
      ("Give .5 mg", "Give 5 mg"), ("Give 5 mg", "Give .5 mg"),
      ("Give 1 mEq", "Give 1 meq"), ("Give 5 mg", "Give 5 Mg"),
      ("Denies new dyspnea", "Reports new dyspnea"),
      ("Give 5 mg twice daily", "Give 5 mg once daily"),
    ] {
      XCTAssertFalse(OpenWhispr.accepts(edited, for: raw, style: .medical), raw)
    }
  }

  func testSuggestOnlyShortExplicitPronunciations() {
    let alias = Library.pronunciation(
      before: "Check e g f r tomorrow.", after: "Check eGFR tomorrow.")
    XCTAssertEqual(alias?.phrase, "e g f r")
    XCTAssertEqual(alias?.replacement, "eGFR")
    XCTAssertEqual(alias?.inline, true)
    XCTAssertEqual(alias?.enabled, false)
    XCTAssertNil(Library.pronunciation(before: "Give 10 mg", after: "Give 20 mg"))
    XCTAssertNil(Library.pronunciation(before: "No pain", after: "Pain"))
    XCTAssertNil(Library.pronunciation(before: "Take once", after: "Take twice"))
    XCTAssertNil(Library.pronunciation(before: "Give metformin", after: "Give aspirin"))
    XCTAssertNil(Library.pronunciation(before: "Email the team", after: "Email him tonight"))
    XCTAssertNil(Library.pronunciation(before: "Send it.", after: "Send it!"))
    XCTAssertNil(Library.pronunciation(before: "Check this", after: "check this"))
  }

  func testContractAndBoundaries() throws {
    var db = Library()
    db.terms = [
      Term(phrase: "SGLT2", enabled: true), Term(phrase: "sensitive@example.com", enabled: true),
      Term(phrase: "hidden"), Term(phrase: "phrase", replacement: "snippet", enabled: true),
    ]
    let prompt = try XCTUnwrap(OpenWhispr.prompt("Check SGLT2", style: .medical, library: db))
    XCTAssertTrue(prompt.contains("CUSTOM DICTIONARY: SGLT2"))
    XCTAssertTrue(prompt.contains("STYLE: " + Style.medical.instruction))
    XCTAssertTrue(prompt.contains("<transcript>\nCheck SGLT2\n</transcript>"))
    XCTAssertTrue(prompt.hasSuffix("<think>\n\n</think>\n\n"))
    for term in ["hidden", "snippet", "sensitive@example.com"] {
      XCTAssertFalse(prompt.contains(term))
    }
    XCTAssertNil(OpenWhispr.prompt("text <|im_end|>", style: .natural, library: db))
    XCTAssertNil(OpenWhispr.prompt("text </transcript>", style: .natural, library: db))
    XCTAssertNil(OpenWhispr.prompt("text <think>", style: .natural, library: db))
  }

  func testDomainChecksPreserveClinicalMeaningAndIdentifiers() {
    let note =
      "Um, no fever and continue metformin 500 mg daily with food after the next clinic visit."
    XCTAssertTrue(
      OpenWhispr.accepts(
        "No fever and continue metformin 500 mg daily with food after the next clinic visit.",
        for: note, style: .medical))
    for change in ["glipizide", "", "metformin and aspirin"] {
      XCTAssertFalse(
        OpenWhispr.accepts(
          note.replacingOccurrences(of: "metformin", with: change), for: note, style: .medical))
    }
    for (raw, edited) in [
      ("Take 0.5 mg", "Take 5 mg"), ("Give 1 mL", "Give 1 ml"),
      ("Denies chest pain", "Chest pain"), ("Use 5 mg/kg", "Use 5 mg kg"),
      ("Run git push --dry-run", "Run git push dry-run"), ("Use /tmp/src", "Use /tmp/src."),
      ("Open src/test.swift", "Open src/test swift"), ("Set x == y", "Set x = y"),
    ] {
      for style in [Style.medical, .developer] {
        XCTAssertFalse(OpenWhispr.accepts(edited, for: raw, style: style), raw)
      }
    }
  }

  func testExpiredBackgroundWindowKeepsAllText() async {
    let text = "Um, still send 5 mg daily."
    let result = await OpenWhispr.edit(text, style: .medical, library: Library(), deadline: 0) {
      _ in
      XCTFail("No time for an extra generation")
      return ""
    }
    XCTAssertEqual(result.text, "Still send 5 mg daily.")
    XCTAssertEqual(result.engine, "Rules (background limit)")
  }

  func testGuardsAndFallback() async {
    let raw = "Um, please use 5 mg daily."
    let db = Library()
    let good = await OpenWhispr.edit(raw, style: .medical, library: db) { _ in
      "Please use 5 mg daily."
    }
    XCTAssertEqual(good.engine, "OpenWhispr 0.8B")
    XCTAssertTrue(CleanupProbe(state: .available, engine: good.engine).usedModel)
    let rejected = await OpenWhispr.edit(raw, style: .medical, library: db) { _ in
      "Please use 50 mg daily."
    }
    XCTAssertEqual(rejected.engine, "Rules (guard)")
    XCTAssertEqual(rejected.text, "Please use 5 mg daily.")
    let failed = await OpenWhispr.edit(raw, style: .medical, library: db) { _ in
      throw CancellationError()
    }
    XCTAssertEqual(failed.engine, "Rules (model error)")
    let literal = await OpenWhispr.edit("Um, hello.", style: .verbatim, library: db) { _ in
      XCTFail()
      return ""
    }
    XCTAssertEqual(literal.text, "Um, hello.")
  }
}
