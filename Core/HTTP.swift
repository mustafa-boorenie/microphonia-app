import Foundation

enum HTTP {
  enum State { case more, denied, complete(Wire) }
  static func parse(_ data: Data, key: String) -> State {
    let end = Data("\r\n\r\n".utf8)
    guard let boundary = data.range(of: end) else { return data.count > 16384 ? .denied : .more }
    guard boundary.lowerBound < 16384, !key.isEmpty,
      let header = String(data: data[..<boundary.lowerBound], encoding: .utf8)
    else { return .denied }
    let lines = header.components(separatedBy: "\r\n")
    guard lines.first == "POST /flow HTTP/1.1" else { return .denied }
    var fields = [String: String]()
    for line in lines.dropFirst() {
      let parts = line.split(separator: ":", maxSplits: 1)
      guard parts.count == 2 else { return .denied }
      let name = parts[0].lowercased()
      guard fields[name] == nil else { return .denied }
      fields[name] = parts[1].trimmingCharacters(in: .whitespaces)
    }
    guard let auth = fields["authorization"], constantTimeEqual(auth, "Bearer \(key)"),
      fields["transfer-encoding"] == nil,
      let n = Int(fields["content-length"] ?? ""), (1...4_194_304).contains(n)
    else { return .denied }
    let body = data[boundary.upperBound...]
    if body.count < n { return .more }
    guard body.count == n, let message = try? JSONDecoder().decode(Wire.self, from: body) else {
      return .denied
    }
    return .complete(message)
  }

  private static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
    let a = Array(lhs.utf8)
    let b = Array(rhs.utf8)
    guard a.count == b.count else { return false }
    var diff: UInt8 = 0
    for i in 0..<a.count { diff |= a[i] ^ b[i] }
    return diff == 0
  }
}

enum TailnetEndpoint {
  // Accept the Serve hostname with an optional HTTPS port, never userinfo or a path.
  static func url(_ input: String) -> URL? {
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let parts = value.split(separator: ":", omittingEmptySubsequences: false)
    guard (1...2).contains(parts.count),
      parts[0].range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)+\.ts\.net$"#, options: .regularExpression)
        != nil
    else { return nil }
    var components = URLComponents()
    components.scheme = "https"
    components.host = String(parts[0])
    components.path = "/flow"
    if parts.count == 2 {
      guard let port = UInt16(parts[1]), port > 0, String(port) == parts[1] else { return nil }
      components.port = Int(port)
    }
    return components.url
  }
}

enum TailnetFailure {
  static func describe(statusCode: Int, host: String = "") -> String {
    switch statusCode {
    case 403:
      return "your mac didn’t recognize this iphone. pair again in settings."
    case 404:
      return "couldn’t connect to your mac. check your mac connection in settings."
    case 502, 503, 504:
      return "open microphonia on your mac and try again."
    default:
      return "couldn’t reach your mac. try again."
    }
  }

  static func describe(_ error: Error, host: String = "") -> String {
    if let urlError = error as? URLError {
      switch urlError.code {
      case .cancelled:
        return "cancelled."
      case .timedOut:
        return timedOut(host: host)
      case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
        return "your iphone appears to be offline."
      case .cannotFindHost, .dnsLookupFailed:
        return "turn on tailscale on your iphone to connect to your mac."
      case .cannotConnectToHost:
        return "couldn’t connect to your mac. check your mac connection in settings."
      case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
        .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
        return "couldn’t connect securely to your mac. check tailscale and try again."
      default:
        break
      }
    }
    return "couldn’t reach your mac. try again."
  }

  static func timedOut(host: String = "") -> String {
    "couldn’t reach your mac. make sure it’s awake and tailscale is on."
  }

  static func suggestsTailscaleApp(for message: String) -> Bool {
    message.localizedCaseInsensitiveContains("tailscale")
  }
}
