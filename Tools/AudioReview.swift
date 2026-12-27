import Foundation
#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

/// Only created on explicit request. These files contain text and stay outside
/// the aggregate report directory. No history ID, target or audio is exported.
struct AudioReview {
  struct Row: Codable {
    let id: Int
    let input, a, b: String
  }
  struct Key: Codable {
    let id: Int
    let candidate, engine, scope: String
    let milliseconds: Double
  }

  private var ids = Set<Int>()
  private var rows = [Row]()
  private var keys = [Key]()

  mutating func add(
    spoken: String, candidate: String, baseline: String, engine: String, milliseconds: Double
  ) {
    let first = Bool.random()
    var id: Int
    repeat {
      id = Int.random(in: 1...9_007_199_254_740_991)
    } while !ids.insert(id).inserted
    rows.append(
      Row(id: id, input: spoken, a: first ? candidate : baseline, b: first ? baseline : candidate))
    keys.append(
      Key(
        id: id, candidate: first ? "a" : "b", engine: engine, scope: "endToEnd",
        milliseconds: milliseconds))
  }

  func write(to destination: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
    guard !rows.isEmpty, mkdir(destination.path, 0o700) == 0 else {
      throw CocoaError(.fileWriteFileExists)
    }
    // Sort property names so object serialization cannot reveal candidate side.
    // Neither file reveals the order in which the recordings were processed.
    try encoder.encode(keys.shuffled()).write(
      to: destination.appendingPathComponent("key.json"), options: .withoutOverwriting)
    try encoder.encode(rows.shuffled()).write(
      to: destination.appendingPathComponent("review.json"), options: .withoutOverwriting)
  }

  // The two subprocesses exchange only ephemeral digests. Even if both end
  // with the same number of successes, the missing recordings can differ.
  static func compareCohort(at file: URL, sources: String, successes: String) throws -> Bool? {
    if !FileManager.default.fileExists(atPath: file.path) {
      try JSONEncoder().encode([sources, successes]).write(to: file, options: .withoutOverwriting)
      return nil
    }
    let first = try JSONDecoder().decode([String].self, from: Data(contentsOf: file))
    guard first.count == 2, first[0] == sources else { throw CocoaError(.fileReadCorruptFile) }
    return first[1] == successes
  }
}
