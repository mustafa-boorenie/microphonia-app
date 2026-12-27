import Foundation

@main struct MetricTests {
  static func main() throws {
    precondition(Metrics.distance(["ask", "me"], ["ask", "us", "again"]) == 2)
    precondition(Metrics.distance([String](), ["extra"]) == 1)
    precondition(Metrics.words("A test! 5.3") == ["a", "test", "5", "3"])
    precondition(Metrics.summary([]) == nil)
    precondition(Metrics.summary([1, 2, 3, 4, 5])?.p95 == 5)
    precondition(Metrics.summary((1...20).map(Double.init))?.p95 == 19)
    var score = Accuracy()
    precondition(score.summary == nil)
    score.compare(reference: "A, B.", left: "a b", right: "a", strict: false)
    score.compare(reference: "C", left: "c", right: "c", strict: false)
    precondition(score.summary?.microphoniaError == 0)
    precondition(score.summary?.wisprError == 1.0 / 3.0)
    precondition(score.summary?.wisprExact == 0.5)
    var edited = Accuracy()
    edited.compare(reference: "Hi.", left: "Hi", right: "Hi.", strict: true)
    precondition(edited.summary?.microphoniaError == 0.5)
    precondition(edited.summary?.wisprExact == 1)
    precondition(edited.summary?.pairedErrorDeltaUpper95 == 0.5)
    var paired = Accuracy()
    for size in 1...5 {
      let truth = String(repeating: "word ", count: size)
      let output = size.isMultiple(of: 2) ? truth : ""
      paired.compare(reference: truth, left: output, right: output, strict: false)
    }
    precondition(paired.summary?.pairedErrorDeltaUpper95 == 0)
    var weighted = Accuracy()
    weighted.compare(reference: "a", left: "", right: "a", strict: false)
    for _ in 0..<4 {
      let truth = String(repeating: "word ", count: 10)
      weighted.compare(reference: truth, left: truth, right: truth, strict: false)
    }
    // Binomial(5, 0.2) has 95th percentile 3. Draw 3 short clips and 2 long.
    let bound = weighted.summary?.pairedErrorDeltaUpper95
    precondition(bound == 3.0 / 23.0 && weighted.summary?.pairedErrorDeltaUpper95 == bound)
    precondition(weighted.summary?.equalClip.microphonia == 0.2)
    precondition(weighted.summary?.equalClip.wispr == 0)
    precondition(weighted.summary?.withoutLongestReference == nil)
    precondition(edited.summary?.withoutLongestReference == nil)
    var unbalanced = Accuracy()
    unbalanced.compare(
      reference: "very long sentence here", left: "", right: "very long sentence here",
      strict: false)
    unbalanced.compare(reference: "brief", left: "brief", right: "", strict: false)
    precondition(unbalanced.summary?.microphoniaError == 0.8)
    precondition(unbalanced.summary?.equalClip.microphonia == 0.5)
    precondition(unbalanced.summary?.equalClip.wispr == 0.5)
    precondition(unbalanced.summary?.withoutLongestReference?.microphonia == 0)
    precondition(unbalanced.summary?.withoutLongestReference?.wispr == 1)
    var better = Accuracy()
    better.compare(reference: "one two", left: "one two", right: "one", strict: false)
    precondition(better.summary?.pairedErrorDeltaUpper95 == -0.5)
    let refs = try JSONDecoder().decode(
      [String: Reference].self, from: Data(#"{"x":"legacy","y":{"spoken":"x","clean":"Y!"}}"#.utf8))
    precondition(refs["x"]?.clean == nil && refs["y"]?.clean == "Y!")
    var stages = RewriteStages()
    stages.record(
      engine: "Rules (guard)", seconds: 0.3, raw: "go now", output: "Go now.",
      truth: "Go now.", baseline: "Go now.", availability: .available)
    stages.record(
      engine: "Apple Intelligence", seconds: 0.5, raw: "Stay.", output: "Go.",
      truth: "Stay.", baseline: "Stay.")
    stages.record(
      engine: "Apple Intelligence + Rules (guard)", seconds: 1.2, raw: "hi",
      output: "Hi.", truth: nil, baseline: nil)
    let breakdown = stages.report
    precondition(breakdown.count == 3)
    precondition(breakdown["Rules (guard)"]?.improved == 1)
    precondition(breakdown["Apple Intelligence"]?.worsened == 1)
    precondition(breakdown["Apple Intelligence"]?.versusWispr?.microphoniaError == 0.5)
    precondition(breakdown["Apple Intelligence + Rules (guard)"]?.versusWispr == nil)
    precondition(breakdown["Apple Intelligence + Rules (guard)"]?.seconds.p95 == 1.2)
    precondition(stages.fallbackClips == 2)
    precondition(stages.states == ["available": 1, "notChecked": 2])
    stages.record(
      engine: "Rules", seconds: 0.001, raw: "hello", output: "Hello.", truth: nil, baseline: nil,
      availability: .disabled)
    precondition(stages.fallbackClips == 2)
    precondition(stages.report["Rules"]?.seconds.n == 1)
    // A win count can obscure one large regression.
    var edits = RewriteStages()
    for _ in 0..<10 {
      edits.record(
        engine: "Rules", seconds: 1, raw: "before", output: "after", truth: "after",
        baseline: "after")
    }
    let long = String(repeating: "word ", count: 100)
    edits.record(engine: "Rules", seconds: 1, raw: long, output: "", truth: long, baseline: long)
    precondition(edits.effect?.before == 10.0 / 110)
    precondition(edits.effect?.after == 100.0 / 110)
    precondition(edits.effect?.improved == 10 && edits.effect?.worsened == 1)
    precondition(edits.effect?.referenceTokens == 110)

    var m = Metrics()
    precondition(!m.complete)
    m.selected = 100
    m.requested = 100
    m.compared = 100
    precondition(!m.complete)
    let secret = "not_for_report"
    for _ in 0..<100 {
      m.asr.compare(reference: secret, left: secret, right: secret, strict: false)
      m.cleanup.compare(reference: secret, left: secret, right: secret, strict: true)
      m.final.compare(reference: secret, left: secret, right: secret, strict: true)
    }
    precondition(!m.complete)
    for _ in 0..<100 {
      m.cleanupWords.compare(reference: secret, left: secret, right: secret, strict: false)
      m.finalWords.compare(reference: secret, left: secret, right: secret, strict: false)
    }
    precondition(m.complete && m.paired)
    m.duplicates = 1
    precondition(!m.complete && !m.paired)
    m.duplicates = 0
    m.failed = 1
    precondition(!m.complete)
    m.failed = 0
    m.selected = 99
    precondition(!m.complete)
    let encoded = try JSONEncoder().encode(m.report)
    precondition(!String(decoding: encoded, as: UTF8.self).contains(secret))
    try testReview()
    print("Metric tests passed")
  }

  static func testReview() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    var pairs = AudioReview()
    for n in 1...8 {
      pairs.add(
        spoken: "human \(n)", candidate: "new \(n)", baseline: "old \(n)",
        engine: "Rules", milliseconds: Double(n))
    }
    try pairs.write(to: dir)
    let data = try Data(contentsOf: dir.appendingPathComponent("review.json"))
    let keys = try JSONDecoder().decode(
      [AudioReview.Key].self, from: Data(contentsOf: dir.appendingPathComponent("key.json")))
    let rows = try JSONDecoder().decode([AudioReview.Row].self, from: data)
    precondition(rows.count == 8 && Set(rows.map(\.id)).count == 8)
    for row in rows {
      let key = keys.first { $0.id == row.id }!
      let i = Int(key.milliseconds)
      precondition(row.input == "human \(i)")
      precondition((key.candidate == "a" ? row.a : row.b) == "new \(i)")
      precondition((key.candidate == "a" ? row.b : row.a) == "old \(i)")
      precondition(key.scope == "endToEnd")
    }
    let payload = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
    precondition(payload.allSatisfy { Set($0.keys) == ["id", "input", "a", "b"] })
    let attributes = try FileManager.default.attributesOfItem(atPath: dir.path)
    precondition(attributes[.posixPermissions] as? Int == 0o700)
    do {
      try pairs.write(to: dir)
      preconditionFailure("Review was overwritten")
    } catch {}
    let unchanged = try Data(contentsOf: dir.appendingPathComponent("review.json"))
    precondition(data == unchanged)
    let check = dir.appendingPathComponent("cohort")
    let first = try AudioReview.compareCohort(at: check, sources: "aa", successes: "bb")
    let second = try AudioReview.compareCohort(at: check, sources: "aa", successes: "bb")
    let partial = try AudioReview.compareCohort(at: check, sources: "aa", successes: "cc")
    precondition(first == nil && second == true && partial == false)
    do {
      _ = try AudioReview.compareCohort(at: check, sources: "dd", successes: "bb")
      preconditionFailure("A changed recording or reference must break pairing")
    } catch {}
  }
}
