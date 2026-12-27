import Foundation

// Pure state and layout for the iPhone typing keyboard. Views and the text proxy live in Keyboard/.
enum Typing {
  enum Plane: Equatable { case letters, numbers, symbols }
  enum Field: Equatable { case text, email, url, search, twitter, number }
  enum Capitalization: Equatable { case none, words, sentences, all }

  enum Key: Equatable {
    case character(String)
    case shift, delete, space, enter, globe
    case plane(Plane)
  }
  // Widths are in tenths of the keyboard. A `flexible` key takes what the row leaves over.
  struct Cap: Equatable {
    var key: Key
    var width: Double = 1
    static let flexible = 0.0
  }

  // Delete held this many times moves from characters to whole words.
  static let charactersBeforeWords = 20
  static let doubleTap: TimeInterval = 0.3
  static let periodWindow: TimeInterval = 0.8

  static func rows(_ plane: Plane, field: Field, globe: Bool) -> [[Cap]] {
    func characters(_ text: String, width: Double = 1) -> [Cap] {
      text.map { Cap(key: .character(String($0)), width: width) }
    }
    let delete = Cap(key: .delete, width: 1.3)
    var rows: [[Cap]]
    switch plane {
    case .letters:
      rows = [
        characters("qwertyuiop"), characters("asdfghjkl"),
        [Cap(key: .shift, width: 1.3)] + characters("zxcvbnm") + [delete],
      ]
    case .numbers:
      rows = [
        characters("1234567890"), characters("-/:;()$&@\""),
        [Cap(key: .plane(.symbols), width: 1.3)] + characters(".,?!'", width: 1.4) + [delete],
      ]
    case .symbols:
      rows = [
        characters("[]{}#%^*+="), characters("_\\|~<>€£¥•"),
        [Cap(key: .plane(.numbers), width: 1.3)] + characters(".,?!'", width: 1.4) + [delete],
      ]
    }
    var bottom = [Cap(key: .plane(plane == .letters ? .numbers : .letters), width: 1.25)]
    if globe { bottom.append(Cap(key: .globe, width: 1.25)) }
    let space = Cap(key: .space, width: Cap.flexible)
    switch field {
    case .email: bottom += [space] + characters("@.")
    case .url:
      bottom +=
        characters("./", width: globe ? 1.6 : 2) + [
          Cap(key: .character(".com"), width: Cap.flexible)
        ]
    case .search: bottom += [space] + characters(".")
    case .twitter: bottom += [space] + characters("@#")
    case .text, .number: bottom.append(space)
    }
    bottom.append(Cap(key: .enter, width: 2.4))
    rows.append(bottom)
    return rows
  }

  struct Shift: Equatable {
    enum State: Equatable { case off, on, locked }
    private(set) var state = State.off
    private var tapped: TimeInterval?
    var active: Bool { state != .off }

    mutating func tap(at time: TimeInterval) {
      if state != .locked, let tapped, time - tapped < Typing.doubleTap {
        state = .locked
        self.tapped = nil
      } else {
        state = state == .off ? .on : .off
        tapped = time
      }
    }
    // A single shift lasts for one character.
    mutating func typed() {
      if state == .on { state = .off }
      tapped = nil
    }
    // Autocapitalisation never undoes caps lock.
    mutating func automatic(_ capitalize: Bool) {
      if state != .locked { state = capitalize ? .on : .off }
    }
  }

  static func capitalizes(_ rule: Capitalization, before: String?) -> Bool {
    let before = before ?? ""
    switch rule {
    case .none: return false
    case .all: return true
    case .words: return before.last.map(\.isWhitespace) ?? true
    case .sentences:
      guard let last = before.last else { return true }
      guard last.isWhitespace else { return false }
      if last.isNewline { return true }
      var text = before[...]
      while let c = text.last, c.isWhitespace {
        if c.isNewline { return true }
        text.removeLast()
      }
      while let c = text.last, "\"')]}”’".contains(c) { text.removeLast() }
      return text.last.map { ".!?".contains($0) } ?? true
    }
  }

  // Double space: true when the space already typed should become a full stop.
  struct Spacing: Equatable {
    private var last: TimeInterval?
    mutating func space(at time: TimeInterval, before: String?, field: Field) -> Bool {
      defer { last = time }
      guard field != .email, field != .url, let tap = last, time - tap < Typing.periodWindow,
        let before, before.hasSuffix(" "), let previous = before.dropLast().last,
        previous.isLetter || previous.isNumber || "\"')]}”’".contains(previous)
      else { return false }
      last = nil
      return true
    }
    mutating func other() { last = nil }
  }

  // A proxy can represent an empty side of the cursor or no selection as nil or "".
  // Keep hasText independent: missing context doesn't prove the document is empty.
  struct DictationContext: Equatable {
    let before: String
    private let after: String
    private let selection: String
    private let hasText: Bool

    init(before: String?, after: String?, selection: String?, hasText: Bool) {
      self.before = before ?? ""
      self.after = after ?? ""
      self.selection = selection ?? ""
      self.hasText = hasText
    }

    func confirmsInsertion(_ text: String, from original: Self) -> Bool {
      guard hasText, selection.isEmpty, after == original.after, !text.isEmpty, !before.isEmpty,
        !original.before.hasSuffix(before)
      else { return false }

      // The proxy may expose only the tail of a long insertion. If it also shows
      // text preceding the insertion, that part must match the original cursor.
      if text.hasSuffix(before) { return true }
      return before.hasSuffix(text) && original.before.hasSuffix(before.dropLast(text.count))
    }
  }

  // Dictated text put at the cursor gets a space when it would otherwise run into a word.
  static func joined(_ text: String, after before: String?, field: Field) -> String {
    guard field != .email, field != .url, let last = before?.last, !last.isWhitespace,
      !"([{“‘/@#-_".contains(last), let first = text.first,
      first.isLetter || first.isNumber || "\"(“¿¡«".contains(first)
    else { return text }
    return " " + text
  }

  // Characters removed by one word-sized delete: trailing spaces and the word before them.
  static func wordLength(before: String?) -> Int {
    var text = (before ?? "")[...]
    let total = text.count
    while text.last?.isWhitespace == true { text.removeLast() }
    while let c = text.last, !c.isWhitespace { text.removeLast() }
    return max(1, total - text.count)
  }
}
