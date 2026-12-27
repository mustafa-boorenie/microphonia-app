import XCTest

@testable import FlowCore

final class ActivityTests: XCTestCase {
  private var cal: Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/New_York")!
    return cal
  }
  private var today: Date {
    cal.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 10))!
  }
  private func entry(_ text: String, _ offset: Int = 0, _ app: String? = nil) -> Entry {
    Entry(
      id: UUID(), raw: text, text: text, date: cal.date(byAdding: .day, value: offset, to: today)!,
      destination: app)
  }
  func testLegacyAndPrivateSources() throws {
    var db = Library()
    db.examples = [Example(raw: "ignored private example", cleaned: "Ignored", approved: true)]
    db.notes = [Note(body: "legacy"), Note(body: "discarded", deleted: true)]
    let empty = ActivitySummary(db, now: today, calendar: cal)
    XCTAssertEqual(empty.wordCount, 0)
    XCTAssertEqual(empty.noteCount, 1)
    XCTAssertEqual(empty.streak, 0)
    db.history = [entry("three old words")]
    let stored = try JSONEncoder().encode(db)
    XCTAssertFalse(String(decoding: stored, as: UTF8.self).contains("destination"))
    let summary = ActivitySummary(
      try JSONDecoder().decode(Library.self, from: stored), now: today, calendar: cal)
    XCTAssertEqual(summary.wordCount, 3)
    XCTAssertTrue(summary.destinations.isEmpty)
    XCTAssertNil(summary.wordsPerMinute)
    XCTAssertNil(summary.catchphrase)
  }
  func testDatesRespectDSTAndMultipleSessions() {
    var db = Library()
    db.history = [
      entry("a", -2), entry("b", -1), entry("today"), entry("and now"), entry("earlier", -8),
    ]
    let summary = ActivitySummary(db, now: today, calendar: cal)
    XCTAssertEqual(summary.week.map(\.words), [0, 0, 0, 0, 1, 1, 3])
    XCTAssertEqual(summary.streak, 3)
    XCTAssertEqual(summary.wordCount, 6)
    XCTAssertEqual(
      ActivitySummary(db, now: cal.date(byAdding: .day, value: 1, to: today)!, calendar: cal)
        .streak, 3)
    XCTAssertEqual(
      ActivitySummary(db, now: cal.date(byAdding: .day, value: 2, to: today)!, calendar: cal)
        .streak, 0)
  }
  func testProvenanceAndRepeatedPhrases() {
    var db = Library()
    db.history = [
      entry("Please check logs now", 0, "Notes"), entry("Please check logs twice", 0, "Mail"),
      entry("Please check logs there", 0, "Notes"), entry("one more request"),
    ]
    db.history[0].seconds = 2
    db.history[1].seconds = 0
    db.history[0].text = "Ignore a much longer corrected word count."
    for i in 0..<2 { db.history[i].correctedWord = "WebKit" }
    let summary = ActivitySummary(db, now: today, calendar: cal)
    XCTAssertEqual(summary.wordsPerMinute, 120)
    XCTAssertEqual(summary.destinations.map(\.name), ["Notes", "Mail"])
    XCTAssertEqual(summary.destinations.first?.count, 2)
    XCTAssertEqual(summary.knownDestinations, 3)
    XCTAssertEqual(summary.catchphrase, "please check logs")
    XCTAssertEqual(summary.correction, "WebKit")
    db.history = [entry("Please check logs please check logs please check logs")]
    XCTAssertNil(ActivitySummary(db).catchphrase)
    XCTAssertNil(ActivitySummary(db).correction)
  }
  func testScratchpadRecents() {
    let note = Note(body: "\n  Team update  \n\n  First item.\nSecond item.", modified: today)
    let older = Note(body: "Review", modified: today.addingTimeInterval(-10))
    XCTAssertEqual(note.headline, "Team update")
    XCTAssertEqual(note.preview, "First item. Second item.")
    XCTAssertEqual(
      Note.recents([older, note, Note(body: "Team", deleted: true)], query: "").map(\.id),
      [note.id, older.id])
    XCTAssertEqual(Note.recents([older, note], query: "SECOND").map(\.id), [note.id])
    XCTAssertFalse(Note(body: String(repeating: "Long draft ", count: 20)).preview.isEmpty)
  }
}
