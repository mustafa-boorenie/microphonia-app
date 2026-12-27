import AVFoundation
import CryptoKit
import Darwin
import Foundation
import SQLite3

private final class Sampler: @unchecked Sendable {
  private let queue = DispatchQueue(label: "benchmark.memory")
  private var peak = 0.0
  private let timer: DispatchSourceTimer
  init() {
    timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now(), repeating: .milliseconds(50))
    timer.setEventHandler { [weak self] in
      guard let self, let mib = SessionMetrics.footprintMiB() else { return }
      self.peak = max(self.peak, mib)
    }
    timer.resume()
  }
  func finish() -> Double? {
    timer.cancel()
    return queue.sync { peak > 0 ? peak : nil }
  }
}

@main struct Benchmark {
  private static func seconds(_ from: UInt64, _ to: UInt64) -> Double {
    Double(to - from) / 1_000_000_000
  }
  private static func ext(_ bytes: Data) -> String? {
    if bytes.starts(with: "RIFF".utf8) { return "wav" }
    if bytes.starts(with: "caff".utf8) { return "caf" }
    if bytes.dropFirst(4).starts(with: "ftyp".utf8) { return "m4a" }
    if bytes.starts(with: "ID3".utf8) { return "mp3" }
    if bytes.starts(with: "fLaC".utf8) { return "flac" }
    if bytes.starts(with: "OggS".utf8) { return "ogg" }
    if bytes.starts(with: [0x1a, 0x45, 0xdf, 0xa3]) { return "webm" }
    if bytes.count >= 2, bytes[0] == 255, bytes[1] & 224 == 224 {
      if bytes[1] & 6 == 2 { return "mp3" }
      if bytes[1] & 14 == 0 { return "aac" }
    }
    return nil
  }
  private static func decode(_ source: URL, _ target: URL) throws -> Bool {
    let helper = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("audio_formats.py")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = ["-B", helper.path, source.path, target.path]
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus == 0
  }
  private static func duration(_ url: URL) throws -> Double {
    let file = try AVAudioFile(forReading: url)
    let time = Double(file.length) / file.processingFormat.sampleRate
    guard time > 0 && time.isFinite else { throw Problem("Invalid duration") }
    return time
  }
  static func run() async throws -> Metrics {
    let args = CommandLine.arguments
    guard (2...4).contains(args.count) else {
      throw Problem(
        "Pass database path, optional references and optional new private review directory.")
    }
    let verified = args.count >= 3
    let reviewURL = args.count == 4 ? URL(fileURLWithPath: args[3], isDirectory: true) : nil
    var review: AudioReview? = reviewURL != nil ? AudioReview() : nil
    let audioFolder =
      ProcessInfo.processInfo.environment["BENCHMARK_AUDIO_DIR"]
      .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    var sources = SHA256()
    var successes = SHA256()
    var refs = [String: Reference]()
    if verified {
      let data = try Data(contentsOf: URL(fileURLWithPath: args[2]))
      refs = try JSONDecoder().decode([String: Reference].self, from: data)
      guard !refs.isEmpty else { throw Problem("Empty references.") }
      sources.update(data: Data(SHA256.hash(data: data)))
    }
    func hex(_ bytes: SHA256.Digest) -> String {
      bytes.map { String(format: "%02x", $0) }.joined()
    }
    var connection: OpaquePointer?
    defer { sqlite3_close(connection) }
    guard sqlite3_open_v2(args[1], &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
      throw Problem("Cannot open database.")
    }
    var statement: OpaquePointer?
    let sql = """
      SELECT transcriptEntityId, rowid, length(audio), asrText, formattedText FROM History
      WHERE isArchived=0 AND trim(asrText) <> ''
      ORDER BY timestamp DESC, transcriptEntityId
      """
    guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else {
      throw Problem("Incompatible database.")
    }
    defer { sqlite3_finalize(statement) }
    var clip: OpaquePointer?
    guard
      sqlite3_prepare_v2(
        connection, "SELECT audio FROM History WHERE rowid = ?", -1, &clip,
        nil) == SQLITE_OK
    else {
      throw Problem("Cannot read audio rows.")
    }
    defer { sqlite3_finalize(clip) }
    let dictation = ProcessInfo.processInfo.environment["ASR"] == "dictation"
    try await SpeechEngine.install(dictation: dictation)
    var library = Library()
    #if LOCAL_CLEANUP
      guard ModelStore.installed else { throw Problem("Download OpenWhispr in Settings first.") }
      library.cleanup = .openWhispr
      if ProcessInfo.processInfo.environment["CLEANUP"] == "automatic" {
        library.naturalCleanup = .automatic
      }
    #else
      library.cleanup = ProcessInfo.processInfo.environment["CLEANUP"] == "rules" ? .rules : .apple
    #endif
    var m = Metrics()
    m.recognizer = dictation ? "DictationTranscriber" : "SpeechTranscriber"
    m.requested = refs.count
    m.reviewRequested = reviewURL != nil
    // Use one SQLite snapshot for both tasks. Do not reselect transcripts
    // after the idle period, when a row could be missing or modified.
    var fixed = [(raw: String, formatted: String, clean: String)]()
    var recordings = Set<String>()
    m.memory["baseline"] = SessionMetrics.footprintMiB()
    let sampler = Sampler()
    var seen = Set<String>()
    while true {
      let status = sqlite3_step(statement)
      if status == SQLITE_DONE { break }
      guard status == SQLITE_ROW, let key = sqlite3_column_text(statement, 0) else {
        throw Problem("Incomplete database read.")
      }
      let id = String(cString: key)
      if verified && refs[id] == nil { continue }
      let hasAudio = sqlite3_column_int64(statement, 2) > 0
      if !hasAudio && !verified { continue }
      guard !id.isEmpty, seen.insert(id).inserted, let raw = sqlite3_column_text(statement, 3)
      else {
        throw Problem("Missing or repeated history identifier.")
      }
      let original = String(cString: raw)
      let formatted =
        sqlite3_column_text(statement, 4).map { Clean.plain(String(cString: $0)) } ?? ""
      let metadata = try JSONEncoder().encode([id, original, formatted])
      sources.update(data: Data(SHA256.hash(data: metadata)))
      let fixedInput = refs[id]?.clean.flatMap { clean in
        formatted.isEmpty ? nil : (original, formatted, clean)
      }
      guard hasAudio else {
        if let fixedInput { fixed.append(fixedInput) }
        if refs[id]?.audioSHA256 != nil { throw Problem("A labelled recording is missing.") }
        continue
      }
      m.selected += 1
      guard sqlite3_bind_int64(clip, 1, sqlite3_column_int64(statement, 1)) == SQLITE_OK,
        sqlite3_step(clip) == SQLITE_ROW,
        let blob = sqlite3_column_blob(clip, 0)
      else { throw Problem("Missing recording row") }
      let bytes = Data(bytes: blob, count: Int(sqlite3_column_bytes(clip, 0)))
      sqlite3_reset(clip)
      let digest = SHA256.hash(data: bytes)
      sources.update(data: Data(digest))
      let fingerprint = hex(digest)
      if let expected = refs[id]?.audioSHA256 {
        guard expected == fingerprint else {
          throw Problem("Labelled audio has changed. Review the references.")
        }
        m.boundReferences += 1
      }
      guard recordings.insert(fingerprint).inserted else {
        m.duplicates += 1
        continue
      }
      if let fixedInput { fixed.append(fixedInput) }
      let format = ext(bytes)
      m.formats[format ?? "unknown", default: 0] += 1
      guard let suffix = format else {
        m.unsupported += 1
        continue
      }
      let source = audioFolder.appendingPathComponent(
        "benchmark-\(UUID()).\(suffix)")
      try bytes.write(to: source, options: .withoutOverwriting)
      let wav = source.appendingPathExtension("wav")
      defer {
        try? FileManager.default.removeItem(at: source)
        try? FileManager.default.removeItem(at: wav)
      }
      let compressed = suffix == "ogg" || suffix == "webm"
      let url = compressed ? wav : source
      if compressed, (try? decode(source, wav)) != true {
        m.unsupported += 1
        continue
      }
      guard let audioTime = try? duration(url) else {
        m.unsupported += 1
        continue
      }
      let start = DispatchTime.now().uptimeNanoseconds
      guard let output = try? await SpeechEngine.recognize(url, dictation: dictation) else {
        m.failed += 1
        continue
      }
      let middle = DispatchTime.now().uptimeNanoseconds
      let polished = await SpeechEngine.rewriteMeasured(output, style: .natural, library: library)
      let end = DispatchTime.now().uptimeNanoseconds
      let total = seconds(start, end)
      m.recognition.append(seconds(start, middle))
      m.rewrite.append(seconds(middle, end))
      m.engines[polished.engine, default: 0] += 1
      m.pipeline.record(
        engine: polished.engine, seconds: seconds(middle, end),
        raw: output, output: polished.text, truth: refs[id]?.clean, baseline: formatted,
        availability: polished.availability)
      m.audio += audioTime
      if m.compared == 0 {
        m.cold = total
        m.memory["afterFirst"] = SessionMetrics.footprintMiB()
      } else {
        m.warm.append(total)
        if audioTime <= 10 { m.short.append(total) }
      }
      m.compared += 1
      successes.update(data: Data(digest))
      if let ref = refs[id] {
        m.asr.compare(reference: ref.spoken, left: output, right: original, strict: false)
        if let clean = ref.clean, !formatted.isEmpty {
          m.final.compare(reference: clean, left: polished.text, right: formatted, strict: true)
          m.finalWords.compare(
            reference: clean, left: polished.text, right: formatted, strict: false)
          review?.add(
            spoken: ref.spoken, candidate: polished.text, baseline: formatted,
            engine: polished.engine, milliseconds: seconds(middle, end) * 1000)
        }
      }
    }
    try await Task.sleep(for: .seconds(1))
    m.memory["end"] = SessionMetrics.footprintMiB()
    m.memory["sampledPeak"] = sampler.finish()
    if m.compared > 0 {
      try await Task.sleep(for: .seconds(59))
      m.memory["idle60"] = SessionMetrics.footprintMiB()
    }
    if let end = m.memory["end"], let first = m.memory["afterFirst"], m.compared > 1 {
      m.memory["growthAfterFirst"] = end - first
      m.memory["growthPerAdditionalClip"] = (end - first) / Double(m.compared - 1)
    }
    if let file = ProcessInfo.processInfo.environment["BENCHMARK_COHORT_FILE"] {
      do {
        m.sameSuccessfulRecordings = try AudioReview.compareCohort(
          at: URL(fileURLWithPath: file), sources: hex(sources.finalize()),
          successes: hex(successes.finalize()))
      } catch {
        throw Problem(
          "Could not match the two runs. Keep history and references unchanged, then rerun.")
      }
      if m.sameSuccessfulRecordings == false {
        FileHandle.standardError.write(
          Data("Different recordings succeeded. Do not compare the recognizer scores.\n".utf8))
      }
    }
    // Fixed-input scoring includes eligible text even where recognition failed.
    // Run these extra invocations after measuring the pipeline and idle memory.
    for (original, formatted, clean) in fixed {
      let fixedStart = DispatchTime.now().uptimeNanoseconds
      let same = await SpeechEngine.rewriteMeasured(original, style: .natural, library: library)
      let fixedSeconds = seconds(fixedStart, DispatchTime.now().uptimeNanoseconds)
      m.fixed.record(
        engine: same.engine, seconds: fixedSeconds, raw: original,
        output: same.text, truth: clean, baseline: formatted, availability: same.availability)
      m.isolatedEngines[same.engine, default: 0] += 1
      m.cleanup.compare(reference: clean, left: same.text, right: formatted, strict: true)
      m.cleanupWords.compare(reference: clean, left: same.text, right: formatted, strict: false)
    }
    if let reviewURL, let review, m.paired {
      try review.write(to: reviewURL)
    }
    return m
  }

  static func main() async {
    do {
      let result = try await run()
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      print(String(decoding: try encoder.encode(result.report), as: UTF8.self))
      if result.compared == 0 {
        FileHandle.standardError.write(
          Data(
            "No usable clips. Inspect audioFormats, failed and unsupported in the report. For Ogg/WebM install local ffmpeg.\n"
              .utf8))
        exit(3)
      }
      if !result.complete || result.memory["sampledPeak"] == nil { exit(2) }
    } catch {
      // Decoding and database errors can contain private content or paths.
      let note =
        (error as? Problem)?.errorDescription
        ?? "Check JSON references, permissions and installed speech assets."
      FileHandle.standardError.write(Data("Benchmark stopped. \(note)\n".utf8))
      exit(1)
    }
  }
}
