import Foundation

struct Packet: Codable {
  var id: String
  var value: String
  var style = ""
  var date = Date()
}
enum Bridge {
  // Opened by the keyboard when the app is not holding the mic.
  static let armURL = URL(string: "microphonia://keyboard")!
  static let defaults = UserDefaults(
    suiteName: Bundle.main.object(forInfoDictionaryKey: "FlowGroup") as! String)!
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
}
