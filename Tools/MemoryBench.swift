import Foundation

// Fixed, synthetic Natural requests. The first pass fills the session and
// establishes an output check for every subsequent pass in this process.
@main enum MemoryBench {
  static let samples = [
    "please send me the latest draft",
    "Call me tomorrow.",
    "can you check the schedule",
    "Ready for the review?",
    "um please save this for Friday",
    "Thanks for your time!",
    "I think we should wait until tomorrow",
    "The meeting is at noon.",
    "let me know when the package arrives",
    "Please bring the blue folder.",
  ]

  static func memory() throws -> Double {
    #if os(Linux)
      let status = try String(contentsOfFile: "/proc/self/status", encoding: .utf8)
      if let line = status.split(separator: "\n").first(where: { $0.hasPrefix("VmRSS:") }),
        let value = line.split(whereSeparator: \.isWhitespace).dropFirst().first,
        let kib = Double(value)
      {
        return kib / 1024
      }
    #else
      if let value = SessionMetrics.footprintMiB() { return value }
    #endif
    throw CocoaError(.fileReadUnknown)
  }

  static func main() async throws {
    let mode = ProcessInfo.processInfo.environment["CLEANUP"] ?? "automatic"
    guard ["automatic", "openwhispr"].contains(mode), ModelStore.installed else {
      print("Install OpenWhispr first. Set CLEANUP to automatic or openwhispr.")
      exit(1)
    }
    var db = Library()
    db.naturalCleanup = mode == "automatic" ? .automatic : .model
    #if os(Linux)
      print("Linux runner RSS in MiB")
    #else
      print("Mac runner physical footprint in MiB")
    #endif
    print(mode, "baseline", try memory())
    var reference = [(String, String)]()
    var times = [Double]()
    times.reserveCapacity(100)
    var attempts = 0
    var rejected = 0
    var warm = 0.0
    var peak = 0.0
    for pass in 0...10 {
      for (index, input) in samples.enumerated() {
        let start = ProcessInfo.processInfo.systemUptime
        let result = await OpenWhispr.edit(input, style: .natural, library: db) { prompt in
          if pass > 0 { attempts += 1 }
          return try await LocalDecoder.shared.generate(prompt, model: ModelStore.file)
        }
        let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
        guard !result.text.isEmpty,
          [OpenWhispr.name, "Rules", "Rules (guard)"].contains(result.engine)
        else {
          print("Unexpected cleanup result", pass, index, result.engine)
          exit(1)
        }
        if pass == 0 {
          reference.append((result.text, result.engine))
        } else {
          guard reference[index] == (result.text, result.engine) else {
            print("Inconsistent cleanup", pass, index)
            exit(1)
          }
          times.append(ms)
          if result.engine == "Rules (guard)" { rejected += 1 }
        }
        peak = max(peak, try memory())
      }
      let sample = try memory()
      if pass == 0 { warm = sample }
      print("After", pass == 0 ? "warmup" : "\(pass * samples.count) more", sample)
    }
    let last = try memory()
    print("Sampled peak", max(peak, last), "growth over 100", last - warm)
    print("Model calls", attempts, "guard fallbacks", rejected)
    print("100 warm cleanups in ms, p50", times.sorted()[49], "p95", times.sorted()[94])
    print("Waiting one minute for automatic unload…")
    try await Task.sleep(for: .seconds(60))
    print("After 60 seconds idle", try memory())
  }
}
