import Foundation

struct Packet: Codable {
  var id: String
  var value: String
  var style = ""
  var date = Date()
}
struct KeyboardSnapshot: Codable {
  var terms: [Term] = []
  var useDictation = false
  var language = SpeechLanguage.english.rawValue
  var previousLanguage = SpeechLanguage.english.rawValue
}

enum Bridge {
  // Opened by the keyboard only as a fallback when inline mic is unavailable.
  static let armURL = URL(string: "microphonia://keyboard")!
  static let defaults = UserDefaults(
    suiteName: Bundle.main.object(forInfoDictionaryKey: "FlowGroup") as! String)!
  private static let snapshotKey = "keyboardSnapshot"
  private static let historyKey = "keyboardPendingHistory"

  static func send(_ p: Packet, _ name: String) {
    defaults.set(try? JSONEncoder().encode(p), forKey: name)
  }
  static func peek(_ name: String) -> Packet? {
    guard let bytes = defaults.data(forKey: name) else { return nil }
    return try? JSONDecoder().decode(Packet.self, from: bytes)
  }
  @discardableResult
  static func take(_ name: String, matching id: String? = nil) -> Packet? {
    guard let packet = peek(name), id == nil || packet.id == id else { return nil }
    defaults.removeObject(forKey: name)
    return packet
  }

  static func saveKeyboardSnapshot(_ snapshot: KeyboardSnapshot) {
    if let data = try? JSONEncoder().encode(snapshot) {
      defaults.set(data, forKey: snapshotKey)
    }
  }

  static func loadKeyboardSnapshot() -> KeyboardSnapshot? {
    guard let data = defaults.data(forKey: snapshotKey) else { return nil }
    return try? JSONDecoder().decode(KeyboardSnapshot.self, from: data)
  }

  static func appendKeyboardHistory(_ entry: Entry) {
    var existing =
      defaults.data(forKey: historyKey).flatMap {
        try? JSONDecoder().decode([Entry].self, from: $0)
      } ?? []
    existing.insert(entry, at: 0)
    if existing.count > 40 { existing = Array(existing.prefix(40)) }
    if let data = try? JSONEncoder().encode(existing) {
      defaults.set(data, forKey: historyKey)
    }
  }

  static func drainKeyboardHistory() -> [Entry] {
    guard let data = defaults.data(forKey: historyKey),
      let items = try? JSONDecoder().decode([Entry].self, from: data), !items.isEmpty
    else { return [] }
    defaults.removeObject(forKey: historyKey)
    return items
  }
}
