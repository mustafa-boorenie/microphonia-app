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
    XCTAssertEqual(SpeechLanguage.english.resolved(code: "ar", previous: next), .english)
    XCTAssertEqual(auto.resolved(code: nil, previous: .english), .english)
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
  func testDeveloperHintsPrioritizePersonalSpellingAndDeduplicateIgnoringCase() {
    let hints = DeveloperVocabulary.hints(
      ["MyProject", "myproject", "Github", "OtherProject"], style: .veryCasual, coding: true)
    XCTAssertEqual(Array(hints.prefix(3)), ["MyProject", "Github", "OtherProject"])
    XCTAssertEqual(Set(hints.map { $0.lowercased() }).count, hints.count)
  }

  func testDeveloperHintsCapPersonalAndCombinedVocabularyAt100() {
    let personal = (1...101).map { "Project\($0)" }
    let expected = Array(personal.prefix(100))
    XCTAssertEqual(DeveloperVocabulary.hints(personal, style: .developer, coding: false), expected)
    let combined = DeveloperVocabulary.hints(
      Array(personal.prefix(99)), style: .veryCasual, coding: true)
    XCTAssertEqual(combined.count, 100)
    XCTAssertEqual(combined.prefix(99), personal.prefix(99))
  }

  func testCodingContextOrDeveloperStyleEnablesDeveloperVocabulary() {
    let terminal = DeveloperVocabulary.hints([], style: .veryCasual, coding: true)
    let developer = DeveloperVocabulary.hints([], style: .developer, coding: false)
    for term in ["Railway", "Cloudflare", "Kubernetes", "PostgreSQL", "GitHub"] {
      XCTAssertTrue(terminal.contains(term), "Missing terminal hint: \(term)")
      XCTAssertTrue(developer.contains(term), "Missing developer hint: \(term)")
    }
    let natural = DeveloperVocabulary.hints([], style: .natural, coding: false)
    XCTAssertTrue(natural.contains("Microphonia"))
    XCTAssertTrue(natural.contains("SQL"))
    XCTAssertFalse(natural.contains("Railway"))
    XCTAssertFalse(natural.contains("Kubernetes"))
  }

  func testSequelRepairsToSQLOnlyInDatabaseOrSecurityContext() {
    XCTAssertEqual(
      SpeechRepairs.apply("Check for any sequel and injections that were possible."),
      "Check for any SQL injections that were possible.")
    XCTAssertEqual(
      SpeechRepairs.apply("Run a sequel query on the sequel database."),
      "Run a SQL query on the SQL database.")
    XCTAssertEqual(
      SpeechRepairs.apply("I liked the sequel to that movie."),
      "I liked the sequel to that movie.")
  }

  func testDroppedTContractionsRepairOnlyInUnambiguousNegativeContexts() {
    XCTAssertEqual(
      SpeechRepairs.apply(
        "The solution for the iOS keyboard microphone can be to keep the microphone on because that's just awkward and weird."
      ),
      "The solution for the iOS keyboard microphone can't be to keep the microphone on because that's just awkward and weird."
    )
    XCTAssertEqual(
      SpeechRepairs.apply("I can do this anymore."),
      "I can't do this anymore.")
    XCTAssertEqual(
      SpeechRepairs.apply("It can work at all."),
      "It can't work at all.")
    XCTAssertEqual(
      SpeechRepairs.apply("It can work either."),
      "It can't work either.")
    XCTAssertEqual(
      SpeechRepairs.apply("I can seem to find it."),
      "I can't seem to find it.")
    XCTAssertEqual(
      SpeechRepairs.apply("It want work and it want let me post."),
      "It won't work and it won't let me post.")
    XCTAssertEqual(
      SpeechRepairs.apply("I want be able to join."),
      "I won't be able to join.")
    // Affirmative sentences must never be falsely negated.
    XCTAssertEqual(
      SpeechRepairs.apply("You can pick either one."),
      "You can pick either one.")
    XCTAssertEqual(
      SpeechRepairs.apply("I want to go home and I want work."),
      "I want to go home and I want work.")
    XCTAssertEqual(
      SpeechRepairs.apply("The solution can be simple and fast."),
      "The solution can be simple and fast.")
    let natural = DeveloperVocabulary.hints([], style: .natural, coding: false)
    XCTAssertTrue(natural.contains("can't"))
    XCTAssertTrue(natural.contains("won't"))
  }

  func testVerbatimAndMedicalKeepOnlyPersonalHintsEvenWhenCoding() {
    let personal = ["MyProject", "Cloudflare"]
    for style in [Style.verbatim, .medical] {
      for coding in [false, true] {
        XCTAssertEqual(DeveloperVocabulary.hints(personal, style: style, coding: coding), personal)
      }
    }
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

  func testTailnetFailureDiagnosesSpecificCauses() {
    let host = "Mac.Tailnet.ts.net "
    let cases = [
      TailnetFailure.describe(statusCode: 403, host: host),
      TailnetFailure.describe(statusCode: 404, host: host),
      TailnetFailure.describe(statusCode: 502, host: host),
      TailnetFailure.describe(statusCode: 500, host: host),
      TailnetFailure.describe(URLError(.cannotFindHost), host: host),
      TailnetFailure.describe(URLError(.cannotConnectToHost), host: host),
      TailnetFailure.describe(URLError(.timedOut), host: host),
      TailnetFailure.describe(URLError(.notConnectedToInternet), host: host),
      TailnetFailure.describe(URLError(.serverCertificateUntrusted), host: host),
      TailnetFailure.timedOut(host: host),
    ]
    for message in cases {
      XCTAssertFalse(message.contains("127.0.0.1"), message)
      XCTAssertFalse(message.contains("8765"), message)
      XCTAssertFalse(message.contains("http "), message)
      XCTAssertFalse(message.contains("tailscale serve"), message)
      XCTAssertFalse(message.contains("ts.net"), message)
    }
    XCTAssertTrue(TailnetFailure.describe(statusCode: 403).contains("pair again"))
    XCTAssertTrue(TailnetFailure.describe(statusCode: 502).contains("open microphonia"))
    XCTAssertTrue(
      TailnetFailure.suggestsTailscaleApp(for: TailnetFailure.describe(URLError(.cannotFindHost))))
    XCTAssertTrue(TailnetFailure.suggestsTailscaleApp(for: TailnetFailure.timedOut()))
    XCTAssertFalse(
      TailnetFailure.suggestsTailscaleApp(
        for: TailnetFailure.describe(URLError(.notConnectedToInternet))))
    XCTAssertEqual(TailnetFailure.describe(URLError(.cancelled)), "cancelled.")
  }
}
