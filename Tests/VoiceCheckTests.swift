import Foundation
import XCTest

@testable import FlowCore

final class VoiceCheckTests: XCTestCase {
  private func reading(
    _ script: VoiceScript, _ dictation: Bool, raw: String? = nil, text: String? = nil,
    engine: String = "Rules"
  ) -> VoiceCheck.Reading {
    .init(
      dictation: dictation, raw: raw ?? script.spoken, text: text ?? script.expected,
      engine: engine, recognitionMs: 80, cleanupMs: 10)
  }

  func testScriptsAndStrictScoring() {
    XCTAssertEqual(VoiceScript.allCases.count, 6)
    XCTAssertEqual(VoiceScript.meeting.spoken, SpeechSample.prompt)
    XCTAssertEqual(VoiceScript.technical.style, .developer)
    XCTAssertEqual(VoiceScript.clinical.style, .medical)
    XCTAssertGreaterThan(SpeechSample.words(VoiceScript.instructions.spoken).count, 20)
    for script in VoiceScript.allCases {
      let score = reading(script, false).errors(for: script)
      XCTAssertEqual(score.raw, 0)
      XCTAssertEqual(score.final, 0)
      XCTAssertEqual(score.strict, 0)
    }
    let script = VoiceScript.meeting
    let result = reading(
      script, false, raw: script.spoken.lowercased(),
      text: String(script.expected.dropLast())
    ).errors(for: script)
    XCTAssertEqual(result.raw, 0)
    XCTAssertEqual(result.final, 0)
    XCTAssertEqual(result.strict, 1)
  }

  func testCleanupComparesAgainstOneTargetAndFootprintExcludesMissingValues() throws {
    var check = VoiceCheck()
    let example = VoiceScript.restart
    let pair = [reading(example, false), reading(example, true)]
    check.record(example, pair, footprint: 200)
    check.record(example, pair, footprint: 220)
    check.record(.meeting, [reading(.meeting, false), reading(.meeting, true)], footprint: nil)
    let report = check.report
    XCTAssertEqual(report.highestCompletionMiB, 220)
    let score = try XCTUnwrap(report.results.first)
    XCTAssertEqual(score.rawWER, 0)
    XCTAssertGreaterThan(score.beforeCleanupWER, 0)
    XCTAssertEqual(score.finalWER, 0)
    XCTAssertEqual(score.strictError, 0)
    check.reset()
    XCTAssertNil(check.report.highestCompletionMiB)
  }

  func testMatchingUsesOnlyCompletePairsAndOneLatestTakePerPrompt() throws {
    var check = VoiceCheck(dictationFirst: false)
    XCTAssertNil(check.json)
    XCTAssertEqual(check.order, [false, true])
    check.record(.meeting, [reading(.meeting, true)])
    XCTAssertEqual(check.order, [true, false])
    XCTAssertEqual(check.report.paired, 0)
    XCTAssertEqual(check.report.failures, 1)
    XCTAssertTrue(check.report.results.isEmpty)
    check.record(.meeting, [reading(.meeting, true), reading(.meeting, false, raw: "wrong")])
    XCTAssertEqual(check.report.paired, 1)
    XCTAssertEqual(check.report.attempts, 2)
    XCTAssertEqual(check.report.results.first?.rawWER, 1)
    check.record(.meeting, [reading(.meeting, true), reading(.meeting, false)])
    XCTAssertEqual(check.report.paired, 1)
    XCTAssertEqual(check.report.attempts, 3)
    XCTAssertEqual(check.report.failures, 1)
    XCTAssertEqual(check.report.results.first?.rawWER, 0)
    check.record(.meeting, [])
    XCTAssertTrue(check.report.results.isEmpty)
    XCTAssertEqual(check.report.failures, 2)
    XCTAssertEqual(check.report.attempts, 4)
    XCTAssertEqual(check.report.paired, 0)
  }

  func testPairedMetricsUseReferenceCountsAndDoNotExportContent() throws {
    var check = VoiceCheck()
    for script in VoiceScript.allCases {
      check.record(
        script,
        [
          reading(script, true),
          reading(
            script, false, raw: script.spoken + " PRIVATE",
            text: script.expected + " PRIVATE", engine: "PRIVATE"),
        ])
    }
    let count = VoiceScript.allCases.reduce(0) { $0 + SpeechSample.words($1.spoken).count }
    let report = check.report
    XCTAssertEqual(report.paired, 6)
    let first = try XCTUnwrap(report.results.first)
    XCTAssertEqual(first.recognizer, "SpeechTranscriber")
    XCTAssertEqual(first.rawWER, 6 / Double(count), accuracy: 1e-10)
    XCTAssertEqual(first.cleanupMedianMs, 10)
    XCTAssertEqual(first.recognitionMedianMs, 80)
    XCTAssertEqual(first.engines["other"], 6)
    XCTAssertEqual(report.results.last?.finalWER, 0)
    let json = try XCTUnwrap(check.json)
    XCTAssertFalse(json.contains("PRIVATE"))
    for script in VoiceScript.allCases {
      XCTAssertFalse(json.contains(script.spoken))
      XCTAssertFalse(json.contains(script.expected))
    }
    XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(json.utf8)))
    check.reset()
    XCTAssertNil(check.json)
    XCTAssertTrue(check.readings(for: .meeting).isEmpty)
  }

  func testMedianAveragesBothMiddleDurations() {
    var check = VoiceCheck()
    for (prompt, ms) in zip(VoiceScript.allCases, [80, 300, 40, 100]) {
      check.record(
        prompt,
        [false, true].map { dictation in
          .init(
            dictation: dictation, raw: prompt.spoken, text: prompt.expected, engine: "Rules",
            recognitionMs: ms, cleanupMs: ms / 2)
        })
    }
    XCTAssertEqual(check.report.results.first?.recognitionMedianMs, 90)
    XCTAssertEqual(check.report.results.last?.cleanupMedianMs, 45)
  }

  @MainActor func testBackgroundDuringCleanupStopsRemainingWorkAndExcludesTiming() async {
    var open = true
    var stages = [String]()
    let output = await VoiceCheck.measure(
      order: [true, false], current: { open },
      recognize: { _ in
        stages.append("speech")
        return "raw"
      },
      recognitionFinished: { stages.append("delete") },
      clean: { _ in
        open = false
        stages.append("clean")
        return ("discard", "Rules")
      })
    XCTAssertEqual(stages, ["speech", "speech", "delete", "clean"])
    XCTAssertNil(output)
  }

  @MainActor func testSameRecordingIsRecognizedTwiceBeforeCleanupWithNoResultAfterClose() async {
    var stages = [String]()
    var open = true
    let output = await VoiceCheck.measure(
      order: [true, false], current: { open },
      recognize: { dictation in
        stages.append(dictation ? "a" : "b")
        return stages.last!
      },
      clean: { text in
        stages.append("clean " + text)
        return (text, "Rules")
      })
    XCTAssertEqual(stages, ["a", "b", "clean a", "clean b"])
    XCTAssertEqual(output?.map(\.dictation), [false, true])
    let cancelled = await VoiceCheck.measure(
      order: [false, true], current: { open },
      recognize: { _ in
        open = false
        return "discard"
      },
      clean: { _ in
        XCTFail()
        return ("", "")
      })
    XCTAssertNil(cancelled)
  }

  @MainActor func testOneRecognitionFailureStillShowsTheOtherResult() async {
    let output = await VoiceCheck.measure(
      order: [false, true], current: { true },
      recognize: { d in
        if d { throw CancellationError() }
        return "only"
      }, clean: { raw in (raw.uppercased(), "Rules") })
    XCTAssertEqual(output?.map(\.text), ["ONLY"])
  }
}
