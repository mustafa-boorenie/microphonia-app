import Foundation

// Both recognizers hear the same recording. Scripted references distinguish
// what the user reads from what a cleaned dictation should contain.
enum VoiceScript: String, CaseIterable, Identifiable, Sendable {
  case meeting = "everyday."
  case question = "question."
  case restart = "correction."
  case clinical = "medical."
  case technical = "technical."
  case instructions = "long request."

  var id: Self { self }
  var style: Style {
    switch self {
    case .clinical: return .medical
    case .technical: return .developer
    default: return .natural
    }
  }
  var spoken: String {
    switch self {
    case .meeting: return SpeechSample.prompt
    case .question: return "Um, could you check whether the train is still running tonight?"
    case .restart: return "Please move the review to Monday, sorry, Wednesday afternoon."
    case .clinical: return "The report mentions tachycardia but no evidence of atrial fibrillation."
    case .technical: return "Please check the TypeScript compiler and the GitHub Actions workflow."
    case .instructions:
      return
        "Um, please compare the two proposals and summarize the differences for our meeting tomorrow. If the budget changes, wait for approval before sending the final version."
    }
  }
  var expected: String {
    switch self {
    case .question: return "Could you check whether the train is still running tonight?"
    case .restart: return "Please move the review to Wednesday afternoon."
    case .instructions:
      return
        "Please compare the two proposals and summarize the differences for our meeting tomorrow. If the budget changes, wait for approval before sending the final version."
    default: return spoken
    }
  }
}

/// Ephemeral paired test. Only numeric aggregates and fixed labels are exportable.
struct VoiceCheck {
  struct Reading: Sendable, Identifiable {
    let dictation: Bool
    let raw, text, engine: String
    let recognitionMs, cleanupMs: Int
    var id: Bool { dictation }
    var name: String { dictation ? "Dictation + vocabulary" : "SpeechTranscriber" }
    func errors(for script: VoiceScript) -> (raw: Int, before: Int, final: Int, strict: Int) {
      (
        SpeechSample.edits(script.spoken, raw), SpeechSample.edits(script.expected, raw),
        SpeechSample.edits(script.expected, text),
        SpeechSample.distance(
          SpeechSample.strictTokens(script.expected), SpeechSample.strictTokens(text))
      )
    }
  }

  struct Score: Encodable, Identifiable {
    let recognizer: String
    let rawWER, beforeCleanupWER, finalWER, strictError: Double
    let recognitionMedianMs, cleanupMedianMs: Int
    let engines: [String: Int]
    var id: String { recognizer }
  }

  struct Report: Encodable {
    let scope = "Scripted English voice check v1. Latest paired takes only."
    let paired, attempts, failures: Int
    let spokenWords, finalWords, finalTokens: Int
    let highestCompletionMiB: Double?
    let results: [Score]
  }

  private var takes: [VoiceScript: [Reading]] = [:]
  private var attempts = 0
  private var failures = 0
  private var highest: Double?
  private var first: Bool
  init(dictationFirst: Bool = Bool.random()) { first = dictationFirst }
  var order: [Bool] { [first, !first] }
  mutating func reset() { self = VoiceCheck() }

  mutating func record(_ prompt: VoiceScript, _ results: [Reading], footprint: Double? = nil) {
    attempts += 1
    first.toggle()
    let pair = results.sorted { !$0.dictation && $1.dictation }
    let valid = pair.count == Set(pair.map(\.dictation)).count
    takes[prompt] = valid ? pair : []
    if !valid || pair.count != 2 { failures += 1 }
    if let footprint, footprint.isFinite, footprint > 0 { highest = max(highest ?? 0, footprint) }
  }

  func readings(for prompt: VoiceScript) -> [Reading] { takes[prompt] ?? [] }

  var report: Report {
    let paired = VoiceScript.allCases.filter { takes[$0]?.count == 2 }
    let words = paired.reduce(0) { $0 + SpeechSample.words($1.spoken).count }
    let cleaned = paired.reduce(0) { $0 + SpeechSample.words($1.expected).count }
    let tokens = paired.reduce(0) { $0 + SpeechSample.strictTokens($1.expected).count }
    var scores = [Score]()
    for index in 0..<2 where !paired.isEmpty {
      let samples = paired.map { readings(for: $0)[index] }
      let errors = zip(samples, paired).map { $0.errors(for: $1) }
      func median(_ values: [Int]) -> Int {
        let sorted = values.sorted()
        let lower = sorted[(sorted.count - 1) / 2]
        let upper = sorted[sorted.count / 2]
        return Int(((Double(lower) + Double(upper)) / 2).rounded())
      }
      scores.append(
        Score(
          recognizer: samples[0].name,
          rawWER: Double(errors.reduce(0) { $0 + $1.raw }) / Double(words),
          beforeCleanupWER: Double(errors.reduce(0) { $0 + $1.before }) / Double(cleaned),
          finalWER: Double(errors.reduce(0) { $0 + $1.final }) / Double(cleaned),
          strictError: Double(errors.reduce(0) { $0 + $1.strict }) / Double(tokens),
          recognitionMedianMs: median(samples.map(\.recognitionMs)),
          cleanupMedianMs: median(samples.map(\.cleanupMs)),
          engines: Dictionary(grouping: samples, by: { SessionMetrics.category($0.engine) })
            .mapValues(\.count)))
    }
    return Report(
      paired: paired.count, attempts: attempts, failures: failures,
      spokenWords: words, finalWords: cleaned, finalTokens: tokens,
      highestCompletionMiB: highest, results: scores)
  }

  var json: String? {
    guard attempts > 0 else { return nil }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    guard let data = try? encoder.encode(report) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  // Run both ASR passes before loading cleanup weights. A dismissal invalidates
  // in-flight work and prevents any follow-on calls from that test.
  @MainActor static func measure(
    order: [Bool], current: () -> Bool,
    recognize: (Bool) async throws -> String,
    recognitionFinished: () -> Void = {},
    clean: (String) async -> (String, String)
  ) async -> [Reading]? {
    func now() -> Double { ProcessInfo.processInfo.systemUptime }
    func elapsed(_ start: Double) -> Int { Int(((now() - start) * 1000).rounded()) }
    var transcripts: [(Bool, String, Int)] = []
    for dictation in order {
      guard current() else { return nil }
      let start = now()
      if let raw = try? await recognize(dictation), !raw.isEmpty {
        transcripts.append((dictation, raw, elapsed(start)))
      }
    }
    recognitionFinished()
    var readings = [Reading]()
    for (dictation, raw, recognition) in transcripts {
      guard current() else { return nil }
      let start = now()
      let (text, engine) = await clean(raw)
      readings.append(
        Reading(
          dictation: dictation, raw: raw, text: text, engine: engine,
          recognitionMs: recognition, cleanupMs: elapsed(start)))
    }
    guard current() else { return nil }
    return readings.sorted { !$0.dictation && $1.dictation }
  }
}
