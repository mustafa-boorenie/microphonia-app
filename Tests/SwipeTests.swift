import XCTest

@testable import FlowCore

final class SwipeTests: XCTestCase {
  private let decoder = SwipeDecoder(words: """
    the
    to
    too
    two
    as
    see
    people
    would
    word
    worried
    help
    held
    head
    home
    here
    hold
    side
    slide
    since
    sure
    keep
    kind
    key
    keyed
    hello
    world
    swipe
    keyboard
    dad
    """)

  private func trace(_ points: [(CGFloat, CGFloat)]) -> [CGPoint] {
    points.map { CGPoint(x: $0.0, y: $0.1) }
  }

  func testHelloWithOnePassThroughDoubleLAndUnevenSampling() {
    let sparse = trace([(5.5, 1), (2, 0), (8.5, 1), (8, 0)])
    let uneven = trace([
      (5.4, 0.9), (5.2, 0.86), (3.1, 0.31), (2.3, 0.04), (2.2, 0.13),
      (2.4, 0.18), (7.9, 0.85), (8.25, 0.93), (8.3, 0.9), (8.12, 0.17),
    ])
    XCTAssertEqual(decoder.candidates(for: sparse).first, "hello")
    XCTAssertEqual(decoder.candidates(for: uneven).first, "hello")
  }

  func testRoundedTurnsAndCrossedKeys() {
    let world = trace([
      (1.13, 0.18), (6, 0.05), (7.8, 0.1), (7.3, 0.2), (3.3, 0.15),
      (4.2, 0.4), (8.1, 0.84), (8.2, 1.1), (6.5, 1.09), (2.4, 1.23),
    ])
    let swipe = trace([
      (1.65, 1.12), (1.2, 0.4), (1.18, 0.1), (2.7, 0.08), (6.9, -0.09),
      (8.6, 0.08), (8.8, 0.2), (5, 0.15), (2.24, 0.12),
    ])
    let keyboard = trace([
      (7.4, 0.86), (2.22, 0.05), (4.82, 0.07), (5.4, 1.75), (5.75, 1.8),
      (7.91, 0.14), (5.8, 0.28), (0.74, 0.89), (2.86, 0.2), (2.39, 1.06),
    ])
    XCTAssertEqual(decoder.candidates(for: world).first, "world")
    XCTAssertEqual(decoder.candidates(for: swipe).first, "swipe")
    XCTAssertEqual(decoder.candidates(for: keyboard).first, "keyboard")
  }

  func testReturningToAKeyIsNotADoubleLetter() {
    XCTAssertEqual(decoder.candidates(for: trace([(2.5, 1), (0.5, 1), (2.5, 1)])).first, "dad")
    XCTAssertEqual(decoder.candidates(for: trace([(4, 0), (1, 0), (8, 0)])).first, "two")
    XCTAssertEqual(decoder.candidates(for: trace([(4, 0), (8, 0)])), ["to", "too"])
  }

  func testCoincidentPathsUseFrequencyAndReturnThreeDistinctChoices() {
    let stroke = trace([(3, 0), (8, 0), (4, 0)])
    let common = SwipeDecoder(words: "root\nroot\nriot\nrot\nrout")
    let reversed = SwipeDecoder(words: "rout\nrot\nriot\nroot")
    XCTAssertEqual(common.candidates(for: stroke), ["root", "riot", "rot"])
    XCTAssertEqual(reversed.candidates(for: stroke), ["rout", "rot", "riot"])
  }

  func testTapsCorrectionsAndScribblesDoNotCommitWords() {
    XCTAssertEqual(decoder.candidates(for: []), [])
    XCTAssertEqual(decoder.candidates(for: trace([(4, 0), (4, 0)])), [])
    XCTAssertEqual(decoder.candidates(for: trace([(0.5, 1), (1.5, 1)])), [])
    XCTAssertEqual(decoder.candidates(for: trace([(1.5, 1), (1.8, 0.3), (2, 0)])), [])
    // Same endpoints and comparable travel to "world", but the middle goes elsewhere.
    let scribble = trace([(1, 0), (8, 2), (0, 1.9), (6, 0.2), (2.5, 1)])
    XCTAssertEqual(decoder.candidates(for: scribble), [])
  }
}
