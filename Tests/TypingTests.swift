import XCTest

@testable import FlowCore

final class TypingTests: XCTestCase {
  func testShiftCapitalisesOneLetterAndDoubleTapLocks() {
    var shift = Typing.Shift()
    shift.tap(at: 10)
    XCTAssertEqual(shift.state, .on)
    shift.typed()
    XCTAssertEqual(shift.state, .off)

    shift.tap(at: 20)
    shift.tap(at: 20.2)
    XCTAssertEqual(shift.state, .locked)
    shift.typed()
    shift.automatic(false)
    XCTAssertEqual(shift.state, .locked)
    shift.tap(at: 30)
    XCTAssertEqual(shift.state, .off)

    shift.tap(at: 40)
    shift.tap(at: 41)
    XCTAssertEqual(shift.state, .off)
  }

  // A double tap on an automatically shifted keyboard still reaches caps lock.
  func testDoubleTapLocksFromAutomaticShift() {
    var shift = Typing.Shift()
    shift.automatic(true)
    shift.tap(at: 1)
    shift.tap(at: 1.1)
    XCTAssertEqual(shift.state, .locked)
  }

  func testAutocapitalisationFollowsTheField() {
    func caps(_ text: String?, _ rule: Typing.Capitalization = .sentences) -> Bool {
      Typing.capitalizes(rule, before: text)
    }
    XCTAssertTrue(caps(nil))
    XCTAssertTrue(caps("Done. "))
    XCTAssertTrue(caps("He said “stop!” "))
    XCTAssertTrue(caps("first line\n"))
    XCTAssertFalse(caps("Done."))
    XCTAssertFalse(caps("and then "))
    XCTAssertTrue(caps("new ", .words))
    XCTAssertFalse(caps("new", .words))
    XCTAssertTrue(caps("abc", .all))
    XCTAssertFalse(caps(nil, .none))
  }

  func testDoubleSpaceMakesOneFullStop() {
    var spacing = Typing.Spacing()
    XCTAssertFalse(spacing.space(at: 1, before: "hello", field: .text))
    XCTAssertTrue(spacing.space(at: 1.2, before: "hello ", field: .text))
    // A third space stays a space.
    XCTAssertFalse(spacing.space(at: 1.4, before: "hello. ", field: .text))
    XCTAssertFalse(spacing.space(at: 1.5, before: "hello.  ", field: .text))
  }

  func testDoubleSpaceNeedsQuickConsecutiveTapsAfterAWord() {
    var spacing = Typing.Spacing()
    _ = spacing.space(at: 1, before: "slow", field: .text)
    XCTAssertFalse(spacing.space(at: 3, before: "slow ", field: .text))

    _ = spacing.space(at: 4, before: "typed", field: .text)
    spacing.other()
    XCTAssertFalse(spacing.space(at: 4.1, before: "typed ", field: .text))

    _ = spacing.space(at: 5, before: "comma,", field: .text)
    XCTAssertFalse(spacing.space(at: 5.1, before: "comma, ", field: .text))

    _ = spacing.space(at: 6, before: "name", field: .email)
    XCTAssertFalse(spacing.space(at: 6.1, before: "name ", field: .email))
  }

  func testDictationAcceptsNilAndEmptyAtTheSameCursor() {
    XCTAssertEqual(
      Typing.DictationContext(before: nil, after: nil, selection: nil, hasText: false),
      Typing.DictationContext(before: "", after: "", selection: "", hasText: false))
    XCTAssertEqual(
      Typing.DictationContext(before: "hello", after: "", selection: nil, hasText: true),
      Typing.DictationContext(before: "hello", after: nil, selection: "", hasText: true))
  }

  func testDictationRejectsChangedContextEvenWhenTextIsHidden() {
    func cursor(_ before: String?, _ after: String?, _ selection: String?) -> Typing.DictationContext {
      Typing.DictationContext(before: before, after: after, selection: selection, hasText: true)
    }
    let start = cursor("a", "b", nil)
    XCTAssertNotEqual(start, cursor("a ", "b", nil))
    XCTAssertNotEqual(start, cursor("a", nil, nil))
    XCTAssertNotEqual(start, cursor("a", "b", " "))
    XCTAssertNotEqual(cursor("a", "b", "x"), cursor("a", "b", "y"))
    XCTAssertNotEqual(
      cursor(nil, nil, nil),
      Typing.DictationContext(before: "", after: "", selection: "", hasText: false))
  }

  func testEmptyEditorMustReportDictatedTextBeforeSuccess() {
    let empty = Typing.DictationContext(before: nil, after: nil, selection: nil, hasText: false)
    let hidden = Typing.DictationContext(before: "", after: "", selection: nil, hasText: true)
    let visible = Typing.DictationContext(before: "hola", after: "", selection: "", hasText: true)
    XCTAssertFalse(empty.confirmsInsertion("hola", from: empty))
    XCTAssertFalse(hidden.confirmsInsertion("hola", from: empty))
    XCTAssertTrue(visible.confirmsInsertion("hola", from: empty))
    // Rich web mail composers (e.g. Outlook iOS with signature below a blank line)
    // start with hasText == true and empty before/after, then report inserted text in before.
    XCTAssertTrue(visible.confirmsInsertion("hola", from: hidden))
  }

  func testDictationNeedsNewTextAtTheCursorBeforeConfirming() {
    func cursor(_ before: String?, after: String? = nil, selection: String? = nil)
      -> Typing.DictationContext {
      Typing.DictationContext(before: before, after: after, selection: selection, hasText: true)
    }
    let start = cursor("say hello")
    XCTAssertFalse(start.confirmsInsertion(" hello", from: start))
    XCTAssertFalse(cursor("hello").confirmsInsertion(" hello", from: start))
    XCTAssertFalse(cursor(nil).confirmsInsertion(" hello", from: start))
    XCTAssertFalse(cursor("wrong hello").confirmsInsertion(" hello", from: start))
    XCTAssertFalse(cursor("say hello hello", after: "x").confirmsInsertion(" hello", from: start))
    XCTAssertFalse(cursor("say hello hello", selection: "x").confirmsInsertion(" hello", from: start))
    XCTAssertTrue(cursor("say hello hello").confirmsInsertion(" hello", from: start))
  }

  func testDictationConfirmsSelectionReplacementAndTruncatedReadback() {
    let start = Typing.DictationContext(before: "one", after: "!", selection: " two", hasText: true)
    func confirms(_ before: String) -> Bool {
      let current = Typing.DictationContext(before: before, after: "!", selection: nil, hasText: true)
      return current.confirmsInsertion(" three four", from: start)
    }
    XCTAssertTrue(confirms("one three four"))
    XCTAssertTrue(confirms("ne three four"))
    XCTAssertTrue(confirms("four"))
    XCTAssertFalse(confirms("one three"))
  }

  func testDictationPreservesSpanishAndArabicPunctuationAtTheCursor() {
    XCTAssertEqual(Typing.joined("¿cómo estás?", after: "hola.", field: .text), " ¿cómo estás?")
    XCTAssertEqual(Typing.joined("¡sí!", after: "dijo", field: .text), " ¡sí!")
    XCTAssertEqual(Typing.joined("كيف حالك؟", after: "مرحبًا،", field: .text), " كيف حالك؟")
    XCTAssertEqual(Typing.joined("، نعم", after: "قال", field: .text), "، نعم")
  }

  func testDictationIsSpacedFromThePreviousWordOnly() {
    XCTAssertEqual(Typing.joined("and more", after: "this", field: .text), " and more")
    XCTAssertEqual(Typing.joined("next one.", after: "done.", field: .text), " next one.")
    XCTAssertEqual(Typing.joined("hi", after: "so ", field: .text), "hi")
    XCTAssertEqual(Typing.joined("hi", after: nil, field: .text), "hi")
    XCTAssertEqual(Typing.joined("aside", after: "(", field: .text), "aside")
    XCTAssertEqual(Typing.joined(", then", after: "first", field: .text), ", then")
    XCTAssertEqual(Typing.joined("example", after: "www", field: .url), "example")
  }

  func testWordDeleteTakesTrailingSpaces() {
    XCTAssertEqual(Typing.wordLength(before: "one two  "), 5)
    XCTAssertEqual(Typing.wordLength(before: "word"), 4)
    XCTAssertEqual(Typing.wordLength(before: nil), 1)
  }

  func testEveryLetterAndTheEssentialKeysAreReachable() {
    let keys = Typing.rows(.letters, field: .text, globe: true).joined().map(\.key)
    for letter in "abcdefghijklmnopqrstuvwxyz" {
      XCTAssertTrue(keys.contains(.character(String(letter))), String(letter))
    }
    for key: Typing.Key in [.shift, .delete, .space, .enter, .globe, .plane(.numbers)] {
      XCTAssertTrue(keys.contains(key))
    }
    XCTAssertFalse(
      Typing.rows(.letters, field: .text, globe: false).joined().contains { $0.key == .globe })
  }

  // No row may be wider than the keyboard, or keys would draw off screen.
  func testRowsFitTheKeyboard() {
    for plane: Typing.Plane in [.letters, .numbers, .symbols] {
      for field: Typing.Field in [.text, .email, .url, .search, .twitter, .number] {
        for globe in [false, true] {
          for row in Typing.rows(plane, field: field, globe: globe) {
            let fixed = row.reduce(0) { $0 + $1.width }
            let flexible = row.contains { $0.width == Typing.Cap.flexible }
            XCTAssertLessThanOrEqual(fixed, flexible ? 9 : 10.001, "\(plane) \(field) \(globe)")
          }
        }
      }
    }
  }
}
