import Foundation

#if canImport(Darwin)
  import Darwin
#endif

enum DictationMode: String, CaseIterable, Encodable {
  case note = "Scratchpad"
  case remote = "Send to Mac"
  case keyboard = "Keyboard"
  case clipboard = "Clipboard"
  case cursor = "Cursor"
  case comparison = "Speech test"

  // Histories store these destinations as written here. Other values are app names.
  static func destinationLabel(_ stored: String) -> String {
    switch stored {
    case note.rawValue, remote.rawValue, keyboard.rawValue, clipboard.rawValue:
      return stored.lowercased()
    default: return stored
    }
  }
}

/// Ephemeral host measurements. No text, application names, device identifiers or
/// raw error strings are included in the shareable report.
struct SessionMetrics {
  enum Failure: String { case setup, recording, recognition, storage, delivery }
  private struct Attempt {
    let route: DictationMode
    let result: RunStats?
    let failure: Failure?
    var audio: Double = 0
    var footprint: Double?
    var idle: Double?
  }

  private var attempts: [Attempt] = []
  var last: RunStats? { attempts.last?.result }
  mutating func reset() { attempts.removeAll() }

  mutating func fail(_ route: DictationMode, _ stage: Failure) {
    append(Attempt(route: route, result: nil, failure: stage))
  }

  mutating func complete(
    _ route: DictationMode, _ result: RunStats, audio: Double, footprint: Double?
  ) {
    append(Attempt(route: route, result: result, failure: nil, audio: audio, footprint: footprint))
  }

  private mutating func append(_ attempt: Attempt) {
    guard attempt.route != .comparison else { return }
    attempts.append(attempt)
    if attempts.count > 101 { attempts.removeFirst() }
  }

  // A suspended process may wake much later. Discard delayed samples.
  mutating func recordIdle(_ footprint: Double?, elapsed: TimeInterval) {
    guard (60...65).contains(elapsed), attempts.last?.result != nil else { return }
    attempts[attempts.count - 1].idle = footprint
  }

  struct Latency: Encodable {
    let n: Int
    let p50, p95: Double
    init?(_ seconds: [Double]) {
      guard let median = RunStats.percentile(seconds, 0.50),
        let high = RunStats.percentile(seconds, 0.95)
      else { return nil }
      n = seconds.count
      p50 = (median * 1000).rounded()
      p95 = (high * 1000).rounded()
    }
  }

  struct Report: Encodable {
    let route: DictationMode
    let completed: Int
    let failures, engines: [String: Int]
    let totalMs, speechMs, cleanupMs, remoteAfterCleanupMs, shortAfterFirstMs: Latency?
    let highestCompletionMiB, completionGrowthMiB, idle60MiB: Double?
  }

  static func category(_ name: String) -> String {
    switch name {
    case OpenWhispr.name: return "OpenWhispr"
    case CleanupEngine.apple.rawValue: return "Apple"
    case "Rules": return "basic"
    case "Snippet", "Verbatim", "Literal": return "bypass"
    default:
      let parts = name.components(separatedBy: " + ")
      if parts.count > 1 { return "mixed" }
      return name.hasPrefix("Rules (") ? "fallback" : "other"
    }
  }

  var reports: [Report] {
    DictationMode.allCases.compactMap { route in
      let group = attempts.filter { $0.route == route }
      guard !group.isEmpty else { return nil }
      let completed = group.filter { $0.result != nil }
      let runs = completed.compactMap(\.result)
      let short = completed.dropFirst().filter { $0.audio > 0 && $0.audio <= 10 }
      let failures = group.compactMap { $0.failure?.rawValue }
      var growth: Double?
      if completed.count > 1, let first = completed.first?.footprint,
        let last = completed.last?.footprint
      {
        growth = last - first
      }
      return Report(
        route: route, completed: runs.count,
        failures: Dictionary(grouping: failures, by: { $0 }).mapValues(\.count),
        engines: Dictionary(grouping: runs, by: { Self.category($0.engine) }).mapValues(\.count),
        totalMs: Latency(runs.map(\.total)), speechMs: Latency(runs.map(\.speech)),
        cleanupMs: Latency(runs.map(\.cleanup)),
        remoteAfterCleanupMs: route == .remote ? Latency(runs.map(\.delivery)) : nil,
        shortAfterFirstMs: Latency(short.compactMap { $0.result?.total }),
        highestCompletionMiB: completed.compactMap(\.footprint).max(), completionGrowthMiB: growth,
        idle60MiB: completed.last?.idle)
    }
  }

  var json: String? {
    guard !attempts.isEmpty else { return nil }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let data = try? encoder.encode(reports) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  #if canImport(Darwin)
    static func footprintMiB() -> Double? {
      var value = task_vm_info_data_t()
      let capacity = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.stride
      var size = mach_msg_type_number_t(capacity)
      let result = withUnsafeMutablePointer(to: &value) {
        $0.withMemoryRebound(to: integer_t.self, capacity: capacity) { pointer in
          task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), pointer, &size)
        }
      }
      return result == KERN_SUCCESS ? Double(value.phys_footprint) / 1_048_576 : nil
    }
  #endif
}
