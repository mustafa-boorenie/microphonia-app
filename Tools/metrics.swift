import Foundation

struct Reference: Decodable {
  let spoken: String
  let clean: String?
  let audioSHA256: String?
  enum Keys: CodingKey { case spoken, clean, audioSHA256 }
  init(from decoder: Decoder) throws {
    if let text = try? decoder.singleValueContainer().decode(String.self) {
      spoken = text
      clean = nil
      audioSHA256 = nil
    } else {
      let values = try decoder.container(keyedBy: Keys.self)
      spoken = try values.decode(String.self, forKey: .spoken)
      clean = try values.decodeIfPresent(String.self, forKey: .clean)
      audioSHA256 = try values.decodeIfPresent(String.self, forKey: .audioSHA256)
    }
  }
}

struct Summary: Encodable {
  let n: Int
  let p50: Double
  let p95: Double
  let max: Double
}

struct Accuracy {
  struct Rates: Encodable {
    let microphonia, wispr: Double
  }
  struct Score: Encodable {
    let clips, referenceTokens: Int
    let microphoniaError, wisprError, microphoniaExact, wisprExact: Double
    let wins, ties, losses: Int
    // microphonia minus Wispr, in error-rate units (one percentage point = 0.01).
    let pairedErrorDeltaUpper95: Double
    let equalClip: Rates
    let withoutLongestReference: Rates?
  }
  private var pairs: [(delta: Int, tokens: Int)] = []
  private var sumLeft = 0.0, sumRight = 0.0
  private var longest = (tokens: 0, left: 0, right: 0, unique: false)
  var n: Int { pairs.count }
  private var tokens = 0, a = 0, b = 0, hitA = 0, hitB = 0, wins = 0, losses = 0
  mutating func compare(reference: String, left: String, right: String, strict: Bool) {
    let truth = Metrics.words(reference, strict)
    guard !truth.isEmpty else { return }
    let x = Metrics.distance(truth, Metrics.words(left, strict))
    let y = Metrics.distance(truth, Metrics.words(right, strict))
    pairs.append((x - y, truth.count))
    sumLeft += Double(x) / Double(truth.count)
    sumRight += Double(y) / Double(truth.count)
    if truth.count > longest.tokens {
      longest = (truth.count, x, y, true)
    } else if truth.count == longest.tokens {
      longest.unique = false
    }
    tokens += truth.count
    a += x
    b += y
    if x == 0 { hitA += 1 }
    if y == 0 { hitB += 1 }
    if x < y { wins += 1 }
    if x > y { losses += 1 }
  }
  // Percentile bootstrap of corpus-level error differences. One draw resamples
  // a whole matched clip, preserving the pair and the reference denominator.
  private func upperBound() -> Double {
    let draws = 10_000
    var seed: UInt64 = 0x4D_4943_524F
    var differences = [Double]()
    differences.reserveCapacity(draws)
    for _ in 0..<draws {
      var delta = 0
      var count = 0
      for _ in 0..<n {
        // Fixed SplitMix64 stream and multiply-high mapping for reproducibility.
        seed &+= 0x9e37_79b9_7f4a_7c15
        var x = seed
        x = (x ^ (x >> 30)) &* 0xbf58_476d_1ce4_e5b9
        x = (x ^ (x >> 27)) &* 0x94d0_49bb_1331_11eb
        x ^= x >> 31
        let sample = pairs[Int(x.multipliedFullWidth(by: UInt64(n)).high)]
        delta += sample.delta
        count += sample.tokens
      }
      differences.append(Double(delta) / Double(count))
    }
    return differences.sorted()[95 * draws / 100 - 1]
  }
  var summary: Score? {
    guard n > 0 else { return nil }
    // Show sensitivity to a single unusually long dictation without dropping it
    // from primary metrics or selecting a favorable case among equal lengths.
    let reduced = tokens - longest.tokens
    let sensitivity =
      longest.unique && reduced > 0
      ? Rates(
        microphonia: Double(a - longest.left) / Double(reduced),
        wispr: Double(b - longest.right) / Double(reduced)) : nil
    return Score(
      clips: n, referenceTokens: tokens, microphoniaError: Double(a) / Double(tokens),
      wisprError: Double(b) / Double(tokens), microphoniaExact: Double(hitA) / Double(n),
      wisprExact: Double(hitB) / Double(n), wins: wins, ties: n - wins - losses, losses: losses,
      pairedErrorDeltaUpper95: upperBound(),
      equalClip: Rates(microphonia: sumLeft / Double(n), wispr: sumRight / Double(n)),
      withoutLongestReference: sensitivity)
  }
}

struct Metrics {
  static func words(_ text: String, _ strict: Bool = false) -> [String] {
    if !strict { return SpeechSample.words(text) }
    return SpeechSample.strictTokens(text)
  }

  static func distance(_ a: [String], _ b: [String]) -> Int {
    SpeechSample.distance(a, b)
  }

  static func summary(_ samples: [Double]) -> Summary? {
    let ordered = samples.sorted()
    guard let last = ordered.last else { return nil }
    let n = ordered.count
    return Summary(n: n, p50: ordered[(n - 1) / 2], p95: ordered[(95 * n - 1) / 100], max: last)
  }
  var pipeline = RewriteStages(), fixed = RewriteStages()
  var recognizer = "unknown"
  var formats = [String: Int]()
  var selected = 0, requested = 0, compared = 0, unsupported = 0, failed = 0
  var asr = Accuracy(), cleanup = Accuracy(), final = Accuracy()
  var cleanupWords = Accuracy(), finalWords = Accuracy()
  var duplicates = 0, boundReferences = 0
  var sameSuccessfulRecordings: Bool?
  var reviewRequested = false
  var recognition = [Double](), rewrite = [Double](), warm = [Double](), short = [Double]()
  var cold: Double?
  var audio = 0.0, engines = [String: Int](), isolatedEngines = [String: Int]()
  var memory = [String: Double]()
  var paired: Bool {
    requested > 0 && requested == selected && compared == selected
      && duplicates == 0 && failed == 0 && unsupported == 0
      && asr.n == compared && cleanup.n == compared && final.n == compared
      && cleanupWords.n == compared && finalWords.n == compared
  }
  var complete: Bool { requested >= 100 && paired && sameSuccessfulRecordings != false }
  struct Report: Encodable {
    let os, recognizer: String
    let audioFormats: [String: Int]
    let requestedReferences, selected, compared, unsupported, failed: Int
    let fullReferenceCoverage100: Bool
    let duplicateRecordings, audioBoundReferences: Int
    let sameSuccessfulRecordings: Bool?
    let privateReviewPairs: Int
    let fixedInputWords, finalWords: Accuracy.Score?
    let pipelineEditEffect, fixedInputEditEffect: RewriteStages.Effect?
    let asrWER, fixedInputCleanup, finalText: Accuracy.Score?
    let firstPipelineSeconds: Double?
    let asrSeconds, cleanupSeconds, warmPipelineSeconds, warmUnder10sPipelineSeconds: Summary?
    let audioSeconds: Double
    let processingSecondsPerAudioSecond: Double?
    let engineCounts, fixedInputEngineCounts: [String: Int]
    let pipelineByEngine, fixedInputByEngine: [String: RewriteStages.Detail]
    let pipelineFallbackClips, fixedInputFallbackClips: Int
    let modelAvailability, fixedInputModelAvailability: [String: Int]
    let processFootprintMiB: [String: Double]
    let parityStatus: String
  }
  var report: Report {
    Report(
      os: ProcessInfo.processInfo.operatingSystemVersionString, recognizer: recognizer,
      audioFormats: formats,
      requestedReferences: requested, selected: selected, compared: compared,
      unsupported: unsupported, failed: failed,
      fullReferenceCoverage100: complete, duplicateRecordings: duplicates,
      audioBoundReferences: boundReferences, sameSuccessfulRecordings: sameSuccessfulRecordings,
      privateReviewPairs: reviewRequested && paired ? compared : 0,
      fixedInputWords: cleanupWords.summary, finalWords: finalWords.summary,
      pipelineEditEffect: pipeline.effect, fixedInputEditEffect: fixed.effect, asrWER: asr.summary,
      fixedInputCleanup: cleanup.summary,
      finalText: final.summary,
      firstPipelineSeconds: cold, asrSeconds: Self.summary(recognition),
      cleanupSeconds: Self.summary(rewrite),
      warmPipelineSeconds: Self.summary(warm), warmUnder10sPipelineSeconds: Self.summary(short),
      audioSeconds: audio,
      processingSecondsPerAudioSecond: audio > 0
        ? (recognition.reduce(0, +) + rewrite.reduce(0, +)) / audio : nil,
      engineCounts: engines, fixedInputEngineCounts: isolatedEngines,
      pipelineByEngine: pipeline.report, fixedInputByEngine: fixed.report,
      pipelineFallbackClips: pipeline.fallbackClips, fixedInputFallbackClips: fixed.fallbackClips,
      modelAvailability: pipeline.states, fixedInputModelAvailability: fixed.states,
      processFootprintMiB: memory,
      parityStatus: "unverified: independent review and paired hardware measurements required")
  }
}

// Separate model successes, guarded rewrites, and mixed long dictations.
// Only fixed engine labels and numeric observations survive this call.
struct RewriteStages {
  struct Effect: Encodable {
    let referenceTokens, improved, worsened, tied: Int
    let before, after: Double
  }
  private var tokenCount = 0, rawEdits = 0, polishedEdits = 0
  var effect: Effect? {
    guard tokenCount > 0 else { return nil }
    return Effect(
      referenceTokens: tokenCount, improved: buckets.values.reduce(0) { $0 + $1.improved },
      worsened: buckets.values.reduce(0) { $0 + $1.worsened },
      tied: buckets.values.reduce(0) { $0 + $1.tied },
      before: Double(rawEdits) / Double(tokenCount),
      after: Double(polishedEdits) / Double(tokenCount))
  }

  struct Bucket {
    var times = [Double]()
    var improved = 0, worsened = 0, tied = 0
    var accuracy = Accuracy()
  }
  struct Detail: Encodable {
    let seconds: Summary
    let improved, worsened, tied: Int
    let versusWispr: Accuracy.Score?
  }
  private var buckets = [String: Bucket]()
  private(set) var fallbackClips = 0
  private(set) var states = [String: Int]()

  mutating func record(
    engine: String, seconds: Double, raw: String, output: String,
    truth: String?, baseline: String?, availability: CleanupReadiness? = nil
  ) {
    states[availability?.rawValue ?? "notChecked", default: 0] += 1
    buckets[engine, default: Bucket()].times.append(seconds)
    if engine.contains("Rules (") { fallbackClips += 1 }
    guard let truth, let baseline, !baseline.isEmpty else { return }
    let tokens = Metrics.words(truth, true)
    guard !tokens.isEmpty else { return }
    let before = Metrics.distance(tokens, Metrics.words(raw, true))
    let after = Metrics.distance(tokens, Metrics.words(output, true))
    tokenCount += tokens.count
    rawEdits += before
    polishedEdits += after
    if after < before {
      buckets[engine]?.improved += 1
    } else if after > before {
      buckets[engine]?.worsened += 1
    } else {
      buckets[engine]?.tied += 1
    }
    buckets[engine]?.accuracy.compare(reference: truth, left: output, right: baseline, strict: true)
  }
  var report: [String: Detail] {
    buckets.compactMapValues { bucket in
      guard let times = Metrics.summary(bucket.times) else { return nil }
      return Detail(
        seconds: times, improved: bucket.improved, worsened: bucket.worsened,
        tied: bucket.tied, versusWispr: bucket.accuracy.summary)
    }
  }
}
