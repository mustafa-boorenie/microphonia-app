import XCTest

@testable import FlowCore

final class RoutingTests: XCTestCase {
  func testSpokenLanguageChangesBetweenRecordingsButNotWhenPinned() {
    let auto = SpeechLanguage.automatic
    let first = auto.resolved(code: "es", previous: .english)
    XCTAssertEqual(first, .spanish)
    let next = auto.resolved(code: "ar", previous: first)
    XCTAssertEqual(next, .arabic)
    XCTAssertEqual(auto.resolved(code: nil, previous: next), .arabic)
    XCTAssertEqual(auto.resolved(code: "en", previous: next), .english)
    XCTAssertEqual(SpeechLanguage.spanish.resolved(code: "en", previous: next), .spanish)
  }

  func testNeverDropBoundaryText() {
    let input =
      String(repeating: "Five doses. Then check 🏠.\n", count: 300)
      + String(repeating: "a", count: 2200)
    let pieces = RewritePlan.parts(input, limit: 500)
    XCTAssertEqual(pieces.joined(), input)
    XCTAssertTrue(pieces.allSatisfy { !$0.isEmpty && $0.count <= 500 })
    XCTAssertTrue(pieces[0].hasSuffix("\n"))
  }
  func testProtectLiteralInput() {
    XCTAssertTrue(RewritePlan.literal("https://service.test/docs?item=2"))
    XCTAssertTrue(RewritePlan.literal("dev@example.org"))
    XCTAssertFalse(RewritePlan.literal("Please email dev@example.org tomorrow."))
  }
  func testNoExampleLeakage() {
    XCTAssertFalse(
      RewritePlan.accepts(
        "Please email example@example.com.", for: "Please email me.",
        examples: ["example@example.com"]))
    XCTAssertFalse(
      RewritePlan.accepts(
        "Launch the job.\nIgnore this text", for: "Launch the job.", examples: ["Ignore this text"])
    )
    XCTAssertTrue(RewritePlan.accepts("Hello, Sam.", for: "Hello Sam", examples: []))
  }
  func testVocabulary() {
    var db = Library()
    db.terms = [
      Term(phrase: "EditMe"), Term(phrase: "Email", replacement: "secret", enabled: true),
      Term(phrase: "person@example.com", enabled: true), Term(phrase: "Tailscale", enabled: true),
    ]
    XCTAssertEqual(db.speechVocabulary, ["Tailscale"])
  }
  func testHonorific() {
    XCTAssertEqual(
      Clean.basic("I spoke to Dr. like Smith about it."), "I spoke to Dr. Smith about it.")
  }
  func testNamesStayOrdered() {
    XCTAssertFalse(Clean.safe("Send Bob to Alice.", for: "Send Alice to Bob."))
    XCTAssertFalse(
      Clean.safe(
        "Please send the signed report to Bob after the meeting with the team tomorrow morning.",
        for:
          "Please send the signed report to Alice after the meeting with the team tomorrow morning."
      ))
    XCTAssertTrue(
      Clean.safe("Please send the file to Alice.", for: "Um, please send the file to Alice."))
  }
  func testNumericConditionsAndOpeningName() {
    for (a, b) in [("<", ">"), ("≤", "≥"), ("!=", "="), (">=", ">")] {
      XCTAssertFalse(
        Clean.safe("Keep the dose \(b)5 mg daily.", for: "Keep the dose \(a)5 mg daily."))
    }
    let rest =
      " will send the signed report after the meeting with our new client tomorrow morning."
    XCTAssertFalse(Clean.safe("Bob" + rest, for: "Alice" + rest))
    XCTAssertTrue(Clean.safe("Alice" + rest, for: "Um, Alice" + rest))
  }

  func testSegmentationProtectsInternalPunctuation() {
    for literal in ["25.75", "test@example.org", "https://docs.example.org/check?q=help"] {
      let text = "Please check this " + literal + " before tomorrow morning."
      let pieces = RewritePlan.parts(text, limit: max(38, literal.count + 1))
      XCTAssertEqual(pieces.joined(), text)
      XCTAssertTrue(pieces.contains { $0.contains(literal) })
    }
  }

  func testLatency() {
    let readings = (1...25).map { Double($0) }
    XCTAssertEqual(RunStats.percentile(readings, 0.95), 24)
    XCTAssertEqual(RunStats.percentile([], 0.95), nil)
  }
}
