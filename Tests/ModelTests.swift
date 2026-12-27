import XCTest

@testable import FlowCore

final class ModelTests: XCTestCase {
  func testAvailabilityReasonsAndProbe() {
    XCTAssertEqual(CleanupReadiness.available.fallback, nil)
    XCTAssertEqual(CleanupReadiness.disabled.fallback, "Rules")
    for state in [
      CleanupReadiness.deviceNotEligible, .appleIntelligenceNotEnabled, .modelNotReady, .unknown,
    ] {
      XCTAssertEqual(state.fallback, "Rules (model unavailable)")
      XCTAssertFalse(state.guidance.isEmpty)
    }
    XCTAssertNotEqual(
      CleanupReadiness.modelNotReady.guidance,
      CleanupReadiness.appleIntelligenceNotEnabled.guidance)
    XCTAssertNotEqual(
      CleanupProbe(state: .available, engine: "Rules (guard)").detail,
      CleanupProbe(state: .available, engine: "Rules (model error)").detail)
    XCTAssertTrue(CleanupProbe(state: .available, engine: "Apple Intelligence").usedModel)
    XCTAssertFalse(
      CleanupProbe(state: .modelNotReady, engine: "Rules (model unavailable)").usedModel)
  }

  func testSampleMeasurement() {
    XCTAssertEqual(SpeechSample.edits("Hi, Sam!", "hi sam"), 0)
    XCTAssertEqual(SpeechSample.edits("meet at noon", "meet at two"), 1)
    XCTAssertEqual(SpeechSample.edits("meet at noon", "meet here now at noon"), 2)
    XCTAssertEqual(SpeechSample.edits("meet at noon", ""), 3)
    XCTAssertEqual(SpeechSample.edits("no change", "change no"), 2)
    XCTAssertTrue(SpeechSample.words(SpeechSample.prompt).count >= 8)
  }
}
