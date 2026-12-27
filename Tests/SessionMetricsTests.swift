import XCTest

@testable import FlowCore

final class SessionMetricsTests: XCTestCase {
  private func sample(_ total: Double, engine: String = OpenWhispr.name) -> RunStats {
    RunStats(
      engine: engine, speech: total * 0.25, cleanup: total * 0.5, delivery: total * 0.25,
      total: total)
  }

  func testResultsAreSeparatedByRouteAndStage() throws {
    var measurements = SessionMetrics()
    measurements.fail(.comparison, .recognition)
    measurements.complete(.comparison, sample(80), audio: 1, footprint: nil)
    XCTAssertTrue(measurements.reports.isEmpty)
    measurements.fail(.remote, .setup)
    measurements.fail(.remote, .delivery)
    measurements.fail(.keyboard, .recognition)
    measurements.complete(.remote, sample(4), audio: 1, footprint: 500)
    measurements.complete(.note, sample(50), audio: 3, footprint: nil)
    measurements.complete(.remote, sample(3), audio: 10.1, footprint: 510)
    measurements.complete(.remote, sample(1), audio: 10, footprint: 502)
    let report = try XCTUnwrap(measurements.reports.first { $0.route == .remote })
    XCTAssertEqual(report.completed, 3)
    XCTAssertEqual(report.failures, ["setup": 1, "delivery": 1])
    XCTAssertEqual(report.totalMs?.p50, 3000)
    XCTAssertEqual(report.remoteAfterCleanupMs?.p95, 1000)
    XCTAssertEqual(report.shortAfterFirstMs?.p95, 1000)
    XCTAssertEqual(report.shortAfterFirstMs?.n, 1)
    XCTAssertEqual(report.cleanupMs?.p95, 2000)
    XCTAssertEqual(report.speechMs?.p95, 1000)
    XCTAssertEqual(report.highestCompletionMiB, 510)
    XCTAssertEqual(report.completionGrowthMiB, 2)
    let note = try XCTUnwrap(measurements.reports.first { $0.route == .note })
    XCTAssertNil(note.remoteAfterCleanupMs)
    XCTAssertNil(note.shortAfterFirstMs)
    let keyboard = try XCTUnwrap(measurements.reports.first { $0.route == .keyboard })
    XCTAssertNil(keyboard.totalMs)
    XCTAssertEqual(keyboard.failures, ["recognition": 1])
  }

  func testOnlyKnownEngineCategoriesAndAggregatesLeaveMemory() throws {
    var measurements = SessionMetrics()
    for engine in [
      OpenWhispr.name, "Rules (guard)", "OpenWhispr 0.8B + Rules (guard)", "Rules",
      "private string",
    ] {
      measurements.complete(.remote, sample(1, engine: engine), audio: 3, footprint: nil)
    }
    let report = try XCTUnwrap(measurements.reports.first)
    XCTAssertEqual(
      report.engines, ["OpenWhispr": 1, "fallback": 1, "mixed": 1, "basic": 1, "other": 1])
    let json = try XCTUnwrap(measurements.json)
    XCTAssertFalse(json.contains("private"))
    XCTAssertFalse(json.contains("duration"))
    XCTAssertTrue(json.contains("Send to Mac"))
    XCTAssertTrue(json.contains("fallback"))
    XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(json.utf8)))
  }

  func testIdleSamplesRequireOneUninterruptedMinuteAfterACompletion() throws {
    var measurements = SessionMetrics()
    measurements.complete(.note, sample(1), audio: 5, footprint: 511)
    measurements.recordIdle(200, elapsed: 59)
    measurements.recordIdle(210, elapsed: 70)
    XCTAssertNil(measurements.reports.first?.idle60MiB)
    measurements.recordIdle(188, elapsed: 60.2)
    XCTAssertEqual(measurements.reports.first?.idle60MiB, 188)
    measurements.complete(.note, sample(2), audio: 6, footprint: 512)
    XCTAssertNil(measurements.reports.first?.idle60MiB)
    measurements.fail(.remote, .setup)
    measurements.recordIdle(120, elapsed: 60)
    XCTAssertNil(measurements.reports.first?.idle60MiB)
    measurements.reset()
    measurements.recordIdle(120, elapsed: 60)
    XCTAssertNil(measurements.json)
  }

  func testRollingLimitCountsFailuresAndHandlesMissingSamples() throws {
    var measurements = SessionMetrics()
    measurements.fail(.remote, .setup)
    measurements.complete(.cursor, sample(1), audio: 8, footprint: nil)
    for n in 1...100 {
      measurements.complete(.cursor, sample(Double(n)), audio: 0, footprint: Double(n))
    }
    XCTAssertEqual(measurements.reports.count, 1)
    let report = try XCTUnwrap(measurements.reports.first)
    XCTAssertEqual(report.completed, 101)
    XCTAssertNil(report.completionGrowthMiB)
    XCTAssertNil(report.shortAfterFirstMs)
    measurements.fail(.cursor, .delivery)
    XCTAssertEqual(measurements.reports.first?.completed, 100)
    measurements.reset()
    XCTAssertTrue(measurements.reports.isEmpty)
    XCTAssertNil(measurements.json)
    XCTAssertNil(measurements.last)
  }
}
