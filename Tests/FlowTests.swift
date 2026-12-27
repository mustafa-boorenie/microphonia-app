import XCTest

@testable import FlowCore

final class FlowTests: XCTestCase {
  func testImport() throws {
    let data = Data(
      #"[{"raw":"first","cleaned":"<ul><li>One</li></ul>"},{"raw":"First","cleaned":"duplicate"},{"raw":"two","cleaned":"two","user_edited":"SECRET"}]"#
        .utf8)
    var db = Library()
    try db.importJSON(data)
    try db.importJSON(data)
    XCTAssertEqual(db.examples.count, 2)
    XCTAssertTrue(db.examples.contains { $0.cleaned == "• One" })
    XCTAssertFalse(String(decoding: try JSONEncoder().encode(db), as: UTF8.self).contains("SECRET"))
  }
  func testPrivateExports() throws {
    let env = ProcessInfo.processInfo.environment
    guard let dict = env["DICTATIONS"], let terms = env["TERMS"] else {
      throw XCTSkip("Optional private data")
    }
    var db = Library()
    for path in [dict, terms] { try db.importJSON(Data(contentsOf: URL(fileURLWithPath: path))) }
    XCTAssertEqual(db.examples.count, 124)
    XCTAssertEqual(db.examples.filter(\.holdout).count, 25)
    XCTAssertTrue(db.relevant("the").isEmpty)
    XCTAssertEqual(db.terms.count, 12)
    XCTAssertFalse(db.terms.contains(where: \.enabled))
  }
  func testGuards() {
    XCTAssertFalse(Clean.safe("Order 10 mg", for: "Order 100 mg"))
    XCTAssertFalse(Clean.safe("I want the red car", for: "I do not want the red car"))
    XCTAssertFalse(Clean.safe("Give me those designs", for: "Give me five of those designs"))
    XCTAssertTrue(Clean.safe("Hello, world.", for: "Hello world"))
    XCTAssertEqual(Clean.basic("Um, hello"), "hello")
  }
  func testTerms() {
    var db = Library()
    db.terms = [
      Term(phrase: "Test", enabled: true), Term(phrase: "msg", replacement: "hello", enabled: true),
    ]
    XCTAssertEqual(db.substitute("test tested msg"), "Test tested msg")
    XCTAssertEqual(db.substitute("MSG"), "hello")
  }
  func testRetrieval() {
    var db = Library()
    db.examples = (0..<8).map {
      Example(raw: "test \($0)", cleaned: "test", approved: true, holdout: $0 == 0)
    }
    XCTAssertEqual(db.relevant("test 0").count, 3)
    XCTAssertFalse(db.relevant("test 0").contains(where: \.holdout))
  }
  func testConflict() {
    var db = Library()
    var note = Note(body: "before")
    let base = [note.id: note.revision]
    db.notes = [note]
    db.notes[0].update("local")
    note.update("remote")
    db.merge([note], baseline: base)
    db.merge([note], baseline: base)
    XCTAssertEqual(db.notes.count, 2)
    XCTAssertTrue(db.notes.contains { $0.body.contains("local") })
    XCTAssertEqual(db.notes[0].body, "remote")
  }
  func testSuggestions() {
    XCTAssertEqual(Library.suggestion(before: "Visit arakis", after: "Visit Arakis."), "Arakis")
    XCTAssertNil(Library.suggestion(before: "A short note", after: "A much longer note"))
  }
  func testDeletion() {
    var db = Library()
    var note = Note(body: "temporary")
    db.notes = [note]
    let base = [note.id: note.revision]
    note.update("", delete: true)
    db.merge([note], baseline: base)
    XCTAssertEqual(db.notes, [note])
  }
  func testTailnetEndpoint() {
    XCTAssertEqual(
      TailnetEndpoint.url("mac.example.ts.net")?.absoluteString, "https://mac.example.ts.net/flow")
    XCTAssertEqual(
      TailnetEndpoint.url(" Mac.Example.ts.net:8443 ")?.absoluteString,
      "https://mac.example.ts.net:8443/flow")
    for invalid in [
      "mac.example.ts.net:", "mac.example.ts.net:0", "mac.example.ts.net:65536",
      "mac.example.ts.net:8443/other", "mac.example.ts.net:8443@elsewhere.net",
      "user@mac.example.ts.net", "mac.example.ts.net.evil.org", "mac.example.ts.net:8443:443",
    ] {
      XCTAssertNil(TailnetEndpoint.url(invalid), invalid)
    }
  }
  func testHTTP() throws {
    let p = Wire(action: .insert, text: "Hello 🌐")
    let body = try JSONEncoder().encode(p)
    let header = Data(
      "POST /flow HTTP/1.1\r\nContent-Length: \(body.count)\r\nAuthorization: Bearer key\r\n\r\n"
        .utf8)
    guard case .more = HTTP.parse(header, key: "key"),
      case .denied = HTTP.parse(header + body, key: "wrong"),
      case .denied = HTTP.parse(header + body + body, key: "key"),
      case .complete(let received) = HTTP.parse(header + body, key: "key")
    else { return XCTFail() }
    XCTAssertEqual(received.id, p.id)
    XCTAssertEqual(received.text, p.text)
  }
}
