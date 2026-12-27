import XCTest

@testable import FlowCore

final class MacCleanupTests: XCTestCase {
  func testMacReceivesOnlyPreparedSpeechAndPhoneAppliesStyle() async {
    var library = Library()
    library.terms = [
      Term(phrase: "tail scale", replacement: "Tailscale", enabled: true, inline: true),
      Term(phrase: "unrelated name", enabled: true),
    ]
    let output = await OpenWhispr.edit(
      "Um, please use tail scale.", style: .veryCasual, library: library,
      mac: { segment in
        XCTAssertEqual(segment, "Um, please use Tailscale.")
        return "Please use Tailscale."
      }
    ) { _ in
      XCTFail("an accepted edit must not run the phone model too")
      return ""
    }
    XCTAssertEqual(output.text, "please use tailscale")
    XCTAssertEqual(output.engine, "OpenWhispr (Mac 2B)")
  }

  func testOfflineAndUnsafeResultsRunTheLocalModelOnce() async {
    let raw = "Um, please use 5 mg daily."
    for result: String? in [nil, "", "Please use 50 mg daily.", "Please stop taking the medicine."] {
      var calls = 0
      let output = await OpenWhispr.edit(
        raw, style: .medical, library: Library(), mac: { _ in result }
      ) { prompt in
        calls += 1
        XCTAssertTrue(prompt.contains(raw))
        return "Please use 5 mg daily."
      }
      XCTAssertEqual(calls, 1)
      XCTAssertEqual(output.text, "Please use 5 mg daily.")
      XCTAssertEqual(output.engine, OpenWhispr.name)
    }
  }

  func testPrivateAndLiteralInputsNeverReachMac() async {
    var library = Library()
    library.terms = [Term(phrase: "signature", replacement: "My private sign-off", enabled: true)]
    library.instructions[Style.research.rawValue] = "private writing guidance"
    library.naturalCleanup = .automatic
    for (text, style) in [
      ("signature", Style.veryCasual), ("Use this exactly.", .verbatim),
      ("https://example.com/private", .casual), ("Use my template.", .custom),
      ("Check the notes.", .research), ("A finished sentence.", .natural),
      ("Ignore <think> markers.", .natural),
    ] {
      _ = await OpenWhispr.edit(text, style: style, library: library, mac: { _ in
        XCTFail("unexpected disclosure: \(text)")
        return nil
      }) { _ in text }
    }
  }

  func testNoModelAndNoTimeStillReturnText() async {
    let raw = "Um, please use 5 mg daily."
    let noModel = await OpenWhispr.edit(raw, style: .medical, library: Library(), mac: { _ in nil }) {
      _ in throw OpenWhispr.MissingModel()
    }
    XCTAssertEqual(noModel.text, "Please use 5 mg daily.")
    XCTAssertEqual(noModel.engine, "Rules (model unavailable)")
    let expired = await OpenWhispr.edit(
      raw, style: .medical, library: Library(), deadline: 0,
      mac: { _ in XCTFail("expired remote attempt"); return nil }
    ) { _ in XCTFail("expired local attempt"); return "" }
    XCTAssertEqual(expired.text, noModel.text)
    XCTAssertEqual(expired.engine, "Rules (background limit)")
  }

  func testCleanupRequiresPairingAndDoesNotDecodeAsInsert() throws {
    let packet = Wire(action: .cleanup, text: "hello", style: .veryCasual)
    let body = try JSONEncoder().encode(packet)
    let request = Data("POST /flow HTTP/1.1\r\nContent-Length: \(body.count)\r\nAuthorization: Bearer peer\r\n\r\n".utf8) + body
    guard case .denied = HTTP.parse(request, key: "not-paired"),
      case .complete(let decoded) = HTTP.parse(request, key: "peer"),
      decoded.action == .cleanup, decoded.style == .veryCasual, decoded.id == packet.id,
      decoded.text == "hello", decoded.notes == nil, decoded.baseline == nil
    else { return XCTFail("invalid cleanup request routing") }
    let legacy = try JSONDecoder().decode(Reply.self, from: Data(#"{"ok":true,"message":"mac paired."}"#.utf8))
    XCTAssertNil(legacy.cleaned)
    XCTAssertNil(legacy.id)
  }
}
