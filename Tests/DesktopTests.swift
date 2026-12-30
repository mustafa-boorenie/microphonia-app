import XCTest

@testable import FlowCore

final class DesktopTests: XCTestCase {
  func testChatRequiresAnEditableTargetAndRejectsProtectedFields() {
    func route(
      _ app: String, _ role: String, _ subrole: String? = nil, editable: Bool? = nil,
      protected: Bool = false, secure: Bool = false
    ) -> EditorInput? {
      EditorInput.route(
        bundle: app, role: role, subrole: subrole, protected: protected, editable: editable,
        secureInput: secure)
    }
    for app in ["com.openai.codex", "com.openai.chat"] {
      XCTAssertEqual(route(app, "AXTextArea"), .keyboard)
      XCTAssertEqual(route(app, "AXGroup", "AXContentEditable"), .keyboard)
      XCTAssertEqual(route(app, "AXGroup", editable: true), .keyboard)
      XCTAssertNil(route(app, "AXWebArea", editable: true))
      XCTAssertNil(route(app, "AXGroup"))
      XCTAssertNil(route(app, "AXTextArea", editable: false))
      XCTAssertNil(route(app, "AXTextField", "AXSecureTextField"))
      XCTAssertNil(route(app, "AXTextField", protected: true))
      XCTAssertNil(route(app, "AXTextArea", secure: true))
    }
    XCTAssertEqual(route("com.apple.TextEdit", "AXTextArea"), .selectedText)
    XCTAssertNil(route("example.editor", "AXGroup", editable: true))

    // Outlook (native + web), Mail, browsers, Office, and Electron rich editors route to .paste
    // while still rejecting non-editable pages, protected fields, and secure input.
    for app in [
      "com.microsoft.Outlook", "com.google.Chrome", "com.apple.Safari", "com.apple.mail",
      "com.microsoft.teams2", "com.microsoft.Word", "com.google.Chrome.app.outlook",
    ] {
      XCTAssertEqual(route(app, "AXTextArea"), .paste, app)
      XCTAssertEqual(route(app, "AXTextField"), .paste, app)
      XCTAssertEqual(route(app, "AXGroup", "AXContentEditable"), .paste, app)
      XCTAssertEqual(route(app, "AXGroup", editable: true), .paste, app)
      XCTAssertEqual(route(app, "AXWebArea", editable: true), .paste, app)
      XCTAssertNil(route(app, "AXWebArea"), app)
      XCTAssertNil(route(app, "AXWebArea", editable: false), app)
      XCTAssertNil(route(app, "AXGroup"), app)
      XCTAssertNil(route(app, "AXTextField", "AXSecureTextField"), app)
      XCTAssertNil(route(app, "AXTextArea", protected: true), app)
      XCTAssertNil(route(app, "AXTextArea", secure: true), app)
    }
  }

  func testChatReadbackRequiresTheWholeEditAtTheOriginalCursor() {
    let sent = "sí نعم"
    let prefix = "\u{10400} "
    let start = prefix.utf16.count
    let caret = start + sent.utf16.count
    let result = prefix + sent + " more"
    XCTAssertTrue(EditorInput.confirmed(sent, in: result, start: start, caret: caret))
    XCTAssertFalse(EditorInput.confirmed(sent, in: result, start: start, caret: start))
    XCTAssertFalse(EditorInput.confirmed(sent, in: prefix + "sí", start: start, caret: caret))
    XCTAssertFalse(EditorInput.confirmed(sent, in: prefix + "abcdef " + sent, start: start, caret: caret))
    XCTAssertFalse(EditorInput.confirmed(sent, in: "", start: 0, caret: 0))
  }

  func testChatEventsDontSubmitAndKeepAccentsAndArabicMarksTogether() {
    let chunks = terminalChunks("sí\r\nنَعَم\tplease", limit: 1)
    let text = chunks.map { String(decoding: $0, as: UTF16.self) }
    XCTAssertEqual(text.joined(), "sí نَعَم please")
    XCTAssertTrue(text.allSatisfy { $0.count == 1 })
  }

  func testTerminalTextIsOneLineWithoutControlCharactersAndKeepsCharactersWhole() {
    let chunks = terminalChunks("\nrm -rf x\r\nthen\u{1b}[A\tgo 👩‍👩‍👧 done\n", limit: 8)
    XCTAssertTrue(chunks.allSatisfy { $0.count <= 8 })
    let pieces = chunks.map { String(decoding: $0, as: UTF16.self) }
    XCTAssertEqual(pieces.joined(), "rm -rf x then [A go 👩‍👩‍👧 done")
    XCTAssertTrue(pieces.contains { $0.contains("👩‍👩‍👧") })
    XCTAssertEqual(terminalChunks(" \n "), [])
  }

  func testSettingsSearchUsesShortcutTermsAndFiltersAcrossWords() {
    for query in [
      "HOLD TO TALK", "push to talk", "Right Option", "change    shortcut",
      "toggle dictation", "keyboard shortcut", "bar scratchpad", "⌥", "hotkey", "quick setup",
      "swap shortcuts", "hands free", "",
    ] {
      XCTAssertTrue(PreferencesPage.general.matches(query), query)
    }
    XCTAssertTrue(PreferencesPage.connection.matches("pair iPhone"))
    XCTAssertTrue(PreferencesPage.speech.matches("OpenWhispr download"))
    XCTAssertTrue(PreferencesPage.speech.matches("automatic cleanup"))
    XCTAssertFalse(PreferencesPage.speech.matches("hold to talk"))
    XCTAssertEqual(PreferencesPage.allCases.filter { $0.matches("reset shortcuts") }, [.general])
  }

  func testSwitchingAnAssignedKeyBetweenHoldAndToggleRequiresAnExplicitSwap() throws {
    let mouse = TalkKey(kind: .mouse, code: 4, flags: 0, label: "Mouse 5")
    let note = TalkKey(kind: .key, code: 45, flags: 3, label: "Scratchpad")
    let keys = TalkBindings(toggle: mouse, hold: .rightOption, scratchpad: note)
    XCTAssertEqual(keys.swapOffer(for: mouse, editing: .hold), .toggle)
    XCTAssertEqual(keys.swapOffer(for: .rightOption, editing: .toggle), .hold)
    XCTAssertNil(keys.swapOffer(for: note, editing: .hold))
    XCTAssertNil(keys.swapOffer(for: .rightOption, editing: .scratchpad))
    XCTAssertNil(keys.swapOffer(for: mouse, editing: .toggle))
    XCTAssertEqual(keys.entries.map { $0.1 }, [mouse, .rightOption, note])
    XCTAssertFalse(TalkBindings.canDispatch(editing: .hold, pendingSwap: nil))
    XCTAssertFalse(TalkBindings.canDispatch(editing: nil, pendingSwap: .toggle))
    XCTAssertTrue(TalkBindings.canDispatch(editing: nil, pendingSwap: nil))
    let confirmed = try XCTUnwrap(keys.preset(.swap))
    XCTAssertEqual(confirmed.entries.map { $0.1 }, [.rightOption, mouse, note])
  }

  func testApproachAndHysteresis() {
    var bar = BarProximity()
    XCTAssertFalse(bar.update(x: 120, y: 20))
    XCTAssertTrue(bar.update(x: -44, y: 20))
    XCTAssertTrue(bar.update(x: 70, y: 40))
    XCTAssertFalse(bar.update(x: 90, y: 70))
    XCTAssertFalse(bar.update(x: 60, y: 20))
    XCTAssertTrue(bar.update(x: 0, y: 0))
    XCTAssertFalse(bar.update(x: 0, y: -30))
  }

  func testOnlyHoverPillReceivesClicksAndRecordingIsKeyboardOnly() {
    XCTAssertNil(BarLayout.resting.hit(x: 0, y: 4))
    XCTAssertNil(BarLayout.passive.hit(x: 0, y: 14))
    XCTAssertEqual(BarLayout.hover.hit(x: 0, y: 8), .dictate)
    XCTAssertNil(BarLayout.hover.hit(x: 40, y: 8))
    XCTAssertNil(BarLayout.hover.hit(x: 0, y: 30))
    // Recording has no physical stop or cancel buttons; keyboard stops and Esc cancels.
    XCTAssertTrue(BarLayout.recording.targets.isEmpty)
    XCTAssertNil(BarLayout.recording.hit(x: -90, y: 14))
    XCTAssertNil(BarLayout.recording.hit(x: 0, y: 14))
    XCTAssertNil(BarLayout.recording.hit(x: 90, y: 14))
  }

  func testShortcutCollisionsUsePhysicalKeysAndKeepPreviousSettings() {
    let toggle = TalkKey(kind: .key, code: 45, flags: 3, label: "Toggle")
    let hold = TalkKey(kind: .key, code: 45, flags: 7, label: "Hold")
    let same = TalkKey(kind: .key, code: 45, flags: 3, label: "New label")
    var bindings = TalkBindings(toggle: toggle, hold: hold, scratchpad: same)
    XCTAssertNil(bindings.scratchpad)
    XCTAssertEqual(bindings.toggle, toggle)
    XCTAssertFalse(bindings.assign(hold, to: .scratchpad))
    XCTAssertFalse(bindings.assign(same, to: .hold))
    XCTAssertEqual(bindings.hold, hold)
    let mouse = TalkKey(kind: .mouse, code: 3, flags: 0, label: "Mouse 4")
    XCTAssertTrue(bindings.assign(mouse, to: .scratchpad))
    XCTAssertTrue(bindings.assign(mouse, to: .scratchpad))
    XCTAssertFalse(bindings.assign(mouse, to: .toggle))
    XCTAssertEqual(bindings.scratchpad, mouse)
  }

  func testLegacyShortcutStorageAndHotKeyIdentifiers() throws {
    let saved = Data(#"{"kind":"modifier","code":61,"flags":0,"label":"Right ⌥"}"#.utf8)
    let toggle = try JSONDecoder().decode(TalkKey.self, from: saved)
    let hold = TalkKey(kind: .key, code: 49, flags: 7, label: "Hold")
    let note = TalkKey(kind: .key, code: 45, flags: 3, label: "Scratchpad")
    let bindings = TalkBindings(toggle: toggle, hold: hold, scratchpad: note)
    XCTAssertEqual(bindings.entries.map { $0.0.rawValue }, [1, 2, 3])
    XCTAssertEqual(bindings.entries.map { $0.1 }, [toggle, hold, note])
    XCTAssertEqual(bindings.toggle.label, "Right ⌥")
    XCTAssertEqual(bindings.toggle.kind, .modifier)
  }

  func testQuickSetupMovesRightOptionBetweenActionsWithoutLosingTheOtherKey() throws {
    let toggle = TalkKey(kind: .mouse, code: 4, flags: 0, label: "Mouse 5")
    let hold = TalkKey(kind: .key, code: 49, flags: 7, label: "Hold")
    let note = TalkKey(kind: .key, code: 45, flags: 3, label: "Scratchpad")
    let original = TalkBindings(toggle: toggle, hold: hold, scratchpad: note)
    let option = TalkKey(kind: .modifier, code: 61, flags: 0, label: "Option (right)")
    let held = try XCTUnwrap(original.preset(.holdRightOption))
    XCTAssertEqual(held.entries.map { $0.1 }, [toggle, option, note])
    let handsFree = try XCTUnwrap(held.preset(.toggleRightOption))
    XCTAssertEqual(handsFree.entries.map { $0.1 }, [option, toggle, note])
    XCTAssertEqual(handsFree.preset(.holdRightOption)?.hold, option)
    XCTAssertEqual(handsFree.preset(.holdRightOption)?.toggle, toggle)
    XCTAssertEqual(original.preset(.toggleRightOption)?.hold, hold)
    XCTAssertEqual(original.preset(.swap)?.entries.map { $0.1 }, [hold, toggle, note])
    XCTAssertEqual(original.entries.map { $0.1 }, [toggle, hold, note])
  }

  func testQuickSetupLeavesScratchpadAndUnassignedBindingsAlone() throws {
    let first = TalkKey(kind: .mouse, code: 3, flags: 0, label: "Mouse 4")
    let second = TalkKey(kind: .mouse, code: 4, flags: 0, label: "Mouse 5")
    let note = TalkKey(kind: .modifier, code: 61, flags: 0, label: "Option (right)")
    let taken = TalkBindings(toggle: first, hold: second, scratchpad: note)
    XCTAssertNil(taken.preset(.toggleRightOption))
    XCTAssertNil(taken.preset(.holdRightOption))
    XCTAssertEqual(taken.preset(.swap)?.scratchpad, note)
    let absent = TalkBindings(toggle: first, hold: second, scratchpad: first)
    let swapped = try XCTUnwrap(absent.preset(.swap))
    XCTAssertNil(swapped.scratchpad)
    XCTAssertEqual(swapped.entries.map { $0.1 }, [second, first])
  }

  func testBarHintTracksRightOptionAfterSwap() throws {
    let toggle = TalkKey(kind: .key, code: 96, flags: 0, label: "F5")
    let hold = TalkKey(kind: .key, code: 97, flags: 0, label: "F6")
    var keys = TalkBindings(toggle: toggle, hold: hold, scratchpad: toggle)
    XCTAssertEqual(keys.barHint(defaultHold: hold), "F5")
    keys = try XCTUnwrap(keys.preset(.holdRightOption))
    XCTAssertEqual(keys.barHint(defaultHold: hold), "hold right ⌥")
    keys = try XCTUnwrap(keys.preset(.toggleRightOption))
    XCTAssertEqual(keys.barHint(defaultHold: hold), "right ⌥")
    XCTAssertTrue(keys.assign(toggle, to: .hold))
    XCTAssertTrue(keys.assign(hold, to: .toggle))
    XCTAssertEqual(keys.barHint(defaultHold: hold), "hold F5")
  }

  func testShortcutCheckConsumesOnlyDuringTestingAndVerifiesRelease() {
    var check = ShortcutCheck()
    XCTAssertFalse(check.consume(.hold, down: true))
    check = .waiting
    XCTAssertTrue(check.consume(.hold, down: false))
    XCTAssertEqual(check, .waiting)
    XCTAssertTrue(check.consume(.hold, down: true))
    XCTAssertTrue(check.consume(.hold, down: true))
    XCTAssertEqual(check, .pressed(.hold))
    XCTAssertTrue(check.consume(.toggle, down: false))
    XCTAssertEqual(check, .pressed(.hold))
    XCTAssertTrue(check.consume(.hold, down: false))
    XCTAssertEqual(check, .verified(.hold))
    for action in [TalkBindings.Action.toggle, .scratchpad] {
      XCTAssertTrue(check.consume(action, down: true))
      XCTAssertTrue(check.consume(action, down: false))
      XCTAssertEqual(check, .verified(action))
    }
    check = .inactive
    XCTAssertFalse(check.consume(.scratchpad, down: true))
  }

  func testHoldOnlyFinishesItsOwnSession() {
    var press = TalkPress()
    XCTAssertEqual(press.down(idle: false, at: 0), .none)
    XCTAssertEqual(press.up(at: 1), .none)
    XCTAssertEqual(press.down(idle: true, at: 2), .start)
    XCTAssertEqual(press.down(idle: true, at: 2.1), .none)
    XCTAssertEqual(press.up(at: 2.5), .stop)
    XCTAssertEqual(press.up(at: 2.6), .none)
    XCTAssertFalse(press.engaged)
  }

  func testDoubleTapKeepsRecordingUntilTheNextPress() {
    var press = TalkPress()
    XCTAssertEqual(press.down(idle: true, at: 0), .start)
    XCTAssertEqual(press.up(at: 0.1), .wait)
    XCTAssertFalse(press.expire(at: 0.2))
    XCTAssertEqual(press.down(idle: false, at: 0.3), .latch)
    XCTAssertEqual(press.up(at: 5), .none)
    XCTAssertFalse(press.expire(at: 6))
    XCTAssertTrue(press.engaged)
    XCTAssertEqual(press.down(idle: false, at: 60), .stop)
    XCTAssertEqual(press.up(at: 61), .none)
    XCTAssertEqual(press.down(idle: true, at: 62), .start)
  }

  func testRapidRightOptionDoubleTapThenLoneTapAndHold() {
    var press = TalkPress()
    XCTAssertEqual(press.down(idle: true, at: 0), .start)
    XCTAssertEqual(press.up(at: 0.025), .wait)
    XCTAssertEqual(press.down(idle: false, at: 0.030), .latch)
    XCTAssertEqual(press.down(idle: false, at: 0.045), .none)  // Repeat, not a third press.
    XCTAssertEqual(press.up(at: 0.055), .none)
    XCTAssertTrue(press.engaged)
    XCTAssertEqual(press.down(idle: false, at: 0.150), .stop)
    XCTAssertEqual(press.up(at: 0.175), .none)

    XCTAssertEqual(press.down(idle: true, at: 0.300), .start)
    XCTAssertEqual(press.up(at: 0.325), .wait)
    XCTAssertFalse(press.expire(at: 0.380))  // The first tap's deadline, not this tap's.
    XCTAssertTrue(press.expire(at: 0.680))

    XCTAssertEqual(press.down(idle: true, at: 0.800), .start)
    XCTAssertEqual(press.down(idle: false, at: 1.050), .none)
    XCTAssertEqual(press.up(at: 1.150), .stop)
    XCTAssertFalse(press.engaged)
  }

  func testLoneTapExpiresOnce() {
    var press = TalkPress()
    XCTAssertEqual(press.down(idle: true, at: 10), .start)
    XCTAssertEqual(press.up(at: 10.1), .wait)
    XCTAssertFalse(press.expire(at: 10.4))
    XCTAssertTrue(press.expire(at: 10.5))
    XCTAssertFalse(press.expire(at: 11))
    XCTAssertEqual(press.down(idle: true, at: 11), .start)
  }

  func testCancelEndsALatchedRecording() {
    var press = TalkPress()
    XCTAssertEqual(press.down(idle: true, at: 0), .start)
    XCTAssertEqual(press.up(at: 0.1), .wait)
    XCTAssertEqual(press.down(idle: false, at: 0.2), .latch)
    press.cancel()
    XCTAssertFalse(press.engaged)
    XCTAssertEqual(press.up(at: 0.3), .none)
    XCTAssertEqual(press.down(idle: true, at: 1), .start)
  }

  func testAudioOwnership() {
    var lease = QuietLease()
    XCTAssertFalse(
      lease.begin(
        alreadyMuted: true,
        mute: {
          XCTFail()
          return true
        }))
    XCTAssertFalse(lease.end(stillMuted: true))
    XCTAssertFalse(lease.begin(alreadyMuted: false, mute: { false }))
    XCTAssertFalse(lease.end(stillMuted: true))
    XCTAssertTrue(lease.begin(alreadyMuted: false, mute: { true }))
    XCTAssertFalse(lease.end(stillMuted: false))
    XCTAssertTrue(lease.begin(alreadyMuted: false, mute: { true }))
    XCTAssertTrue(lease.end(stillMuted: true))
    XCTAssertFalse(lease.end(stillMuted: true))
  }
}
