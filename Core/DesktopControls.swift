import Foundation

// Pointer coordinates are relative to the bottom centre of the capsule.
struct BarProximity {
  private(set) var near = false
  mutating func update(x: Double, y: Double) -> Bool {
    near = abs(x) <= (near ? 130 : 84) && y >= -24 && y <= (near ? 88 : 56)
    return near
  }
}

enum BarAction {
  case dictate, recordNote, openScratchpad, cancel, stop
}

// Use the same capsule bounds to draw the buttons and to let clicks reach
// the window behind the transparent, nonactivating panel.
struct BarTarget {
  let action: BarAction
  let x: Double
  let y: Double
  let width: Double
  let height: Double

  func contains(x: Double, y: Double) -> Bool {
    let radius = height / 2
    let dx = max(0, abs(x - self.x) - (width / 2 - radius))
    let dy = y - self.y
    return dx * dx + dy * dy <= radius * radius
  }
}

enum BarLayout: Equatable {
  case resting
  case actions(scratchpad: Bool)
  case recording, passive

  var targets: [BarTarget] {
    switch self {
    case .resting, .passive: return []
    case .actions(let scratchpad):
      // 50 pt microphone and 30 pt circles, with 3 pt of space between buttons.
      let left = -(scratchpad ? 116.0 : 83.0) / 2
      var buttons = [
        BarTarget(action: .dictate, x: left + 25, y: 15, width: 50, height: 30),
        BarTarget(action: .recordNote, x: left + 68, y: 15, width: 30, height: 30),
      ]
      if scratchpad {
        buttons.append(
          BarTarget(action: .openScratchpad, x: left + 101, y: 15, width: 30, height: 30))
      }
      return buttons
    case .recording:
      return [
        BarTarget(action: .cancel, x: -90, y: 22, width: 34, height: 34),
        BarTarget(action: .stop, x: 90, y: 22, width: 34, height: 34),
      ]
    }
  }

  func hit(x: Double, y: Double) -> BarAction? {
    targets.first { $0.contains(x: x, y: y) }?.action
  }
}

// The box above the bar for dictation with nowhere to go. Its height follows the text.
enum BarBox {
  static let width = 312.0
  static let bottom = 52.0

  static func contains(x: Double, y: Double, height: Double) -> Bool {
    height > 0 && abs(x) <= width / 2 && y >= bottom && y <= bottom + height
  }
}

struct TalkKey: Codable, Equatable {
  static let rightOption = TalkKey(kind: .modifier, code: 61, flags: 0, label: "Right ⌥")
  enum Kind: String, Codable { case key, modifier, mouse }
  let kind: Kind
  let code: UInt32
  let flags: UInt32
  let label: String

  // Saved labels keep their capitals. Key caps such as N and F5 stay as printed.
  var name: String {
    ["Right", "Left", "Space", "Return", "Tab", "Delete", "Mouse", "Key"].reduce(label) {
      $0.replacingOccurrences(of: $1, with: $1.lowercased())
    }
  }

  static func == (l: TalkKey, r: TalkKey) -> Bool {
    l.kind == r.kind && l.code == r.code && l.flags == r.flags
  }
}

struct TalkBindings {
  // The raw IDs are used for saved shortcuts and Carbon hot key events.
  enum Action: UInt32 {
    case toggle = 1
    case hold, scratchpad
  }
  private(set) var toggle: TalkKey
  private(set) var hold: TalkKey
  private(set) var scratchpad: TalkKey?

  init(toggle: TalkKey, hold: TalkKey, scratchpad: TalkKey) {
    self.toggle = toggle
    self.hold = hold
    // A pre-existing dictation binding takes priority over the new default.
    if scratchpad != toggle && scratchpad != hold { self.scratchpad = scratchpad }
  }

  var entries: [(Action, TalkKey)] {
    var pairs = [(Action.toggle, toggle), (.hold, hold)]
    if let scratchpad { pairs.append((.scratchpad, scratchpad)) }
    return pairs
  }

  enum Preset { case holdRightOption, toggleRightOption, swap }

  func barHint(defaultHold: TalkKey) -> String {
    if toggle == .rightOption || hold == defaultHold { return toggle.name }
    return "hold " + hold.name
  }

  // Build a candidate so registration can fail without changing saved keys.
  func preset(_ preset: Preset) -> Self? {
    var result = self
    switch preset {
    case .holdRightOption where toggle != .rightOption:
      guard result.assign(.rightOption, to: .hold) else { return nil }
    case .toggleRightOption where hold != .rightOption:
      guard result.assign(.rightOption, to: .toggle) else { return nil }
    default:
      result.toggle = hold
      result.hold = toggle
    }
    return result
  }

  static func canDispatch(editing: Action?, pendingSwap: Action?) -> Bool {
    editing == nil && pendingSwap == nil
  }

  // A conflict between the two dictation actions can be resolved without
  // losing a binding. Scratchpad always requires its own explicit change.
  func swapOffer(for key: TalkKey, editing action: Action) -> Action? {
    if action == .hold && key == toggle { return .toggle }
    if action == .toggle && key == hold { return .hold }
    return nil
  }

  mutating func assign(_ key: TalkKey, to action: Action) -> Bool {
    guard !entries.contains(where: { $0 != action && $1 == key }) else { return false }
    switch action {
    case .toggle: toggle = key
    case .hold: hold = key
    case .scratchpad: scratchpad = key
    }
    return true
  }
}

// Intercept shortcut actions before dispatch while testing in Settings.
// A release must match a press before we show a successful check.
enum ShortcutCheck: Equatable {
  typealias Action = TalkBindings.Action
  case inactive, waiting
  case pressed(Action)
  case verified(Action)
  init() { self = .inactive }

  mutating func consume(_ action: Action, down: Bool) -> Bool {
    guard self != .inactive else { return false }
    if down {
      self = .pressed(action)
    } else if self == .pressed(action) {
      self = .verified(action)
    }
    return true
  }
}

// Hold to talk, or double-tap to keep recording. Callers supply the time, in seconds.
struct TalkPress {
  static let hold = 0.3  // A press this long is push-to-talk.
  static let window = 0.35  // A second press this soon after a tap keeps recording.

  enum Action: Equatable {
    case none, start, latch, stop
    // The tap may be the first of two: keep recording and call expire after `window`.
    case wait
  }
  private enum Phase: Equatable {
    case idle, latched
    case pressed(at: Double)
    case tapped(at: Double)
  }
  private var phase = Phase.idle
  private var held = false
  // Whether this key owns a recording.
  var engaged: Bool { phase != .idle }

  mutating func down(idle: Bool, at time: Double) -> Action {
    guard !held else { return .none }
    switch phase {
    case .idle:
      guard idle else { return .none }
      phase = .pressed(at: time)
      held = true
      return .start
    case .tapped:
      phase = .latched
      held = true
      return .latch
    case .latched:
      // The release that follows finds nothing held.
      phase = .idle
      return .stop
    case .pressed: return .none
    }
  }
  mutating func up(at time: Double) -> Action {
    guard held else { return .none }
    held = false
    guard case .pressed(let since) = phase else { return .none }
    if time - since >= Self.hold {
      phase = .idle
      return .stop
    }
    phase = .tapped(at: time)
    return .wait
  }
  // True when a lone tap's window has passed, so its recording should be discarded.
  mutating func expire(at time: Double) -> Bool {
    guard case .tapped(let since) = phase, time - since >= Self.window else { return false }
    phase = .idle
    return true
  }
  mutating func cancel() {
    phase = .idle
    held = false
  }
}

// Some rich editors expose a selection for accessibility but can't replace it
// with AXSelectedText. Never treat a whole web page as a typing destination.
enum EditorInput {
  case selectedText, keyboard

  static func route(
    bundle: String, role: String, subrole: String?, protected: Bool, editable: Bool?,
    secureInput: Bool
  ) -> EditorInput? {
    guard !protected, subrole != "AXSecureTextField", editable != false else { return nil }
    let standard = role == "AXTextArea" || role == "AXTextField" || role == "AXComboBox"
    if bundle == "com.openai.codex" || bundle == "com.openai.chat" {
      let rich = role == "AXGroup" && (editable == true || subrole == "AXContentEditable")
      guard !secureInput, standard || rich else { return nil }
      return .keyboard
    }
    return standard ? .selectedText : nil
  }

  // AX locations count UTF-16 code units, not Swift characters. Never confirm
  // an unchanged editor just because the same phrase already occurs elsewhere.
  static func confirmed(_ sent: String, in value: String, start: Int, caret: Int) -> Bool {
    let count = sent.utf16.count
    guard count > 0, start >= 0, caret >= start, caret - start == count,
      caret <= value.utf16.count else { return false }
    return (value as NSString).substring(with: NSRange(location: start, length: count)) == sent
  }
}

// Terminals run a line on Return and act on control characters, so dictation is typed as one
// line, split into pieces small enough for a keyboard event without breaking a character.
func terminalChunks(_ text: String, limit: Int = 20) -> [[UInt16]] {
  var chunks = [[UInt16]]()
  var chunk = [UInt16]()
  for character in text.trimmingCharacters(in: .whitespacesAndNewlines) {
    let control =
      character.isNewline
      || character.unicodeScalars.contains { $0.properties.generalCategory == .control }
    let units = Array((control ? " " : String(character)).utf16)
    if !chunk.isEmpty && chunk.count + units.count > limit {
      chunks.append(chunk)
      chunk = []
    }
    chunk += units
  }
  if !chunk.isEmpty { chunks.append(chunk) }
  return chunks
}

struct QuietLease {
  private var owned = false
  mutating func begin(alreadyMuted: Bool, mute: () -> Bool) -> Bool {
    guard !owned, !alreadyMuted, mute() else { return false }
    owned = true
    return true
  }
  mutating func end(stillMuted: Bool) -> Bool {
    defer { owned = false }
    return owned && stillMuted
  }
}
