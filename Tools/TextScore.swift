import Foundation

// Give editors the raw input alone. Score both sides of the sealed blind trial against
// a complete, independently authored target set. No per-clip information goes to stdout.
@main enum TextScore {
  struct Trial: Decodable {
    let id: Int
    let input, a, b: String
  }
  struct Target: Codable {
    let id: Int
    let input, clean: String
  }
  struct Key: Decodable {
    let id: Int
    let candidate: String
  }
  struct Matches: Encodable {
    var microphonia = 0
    var wispr = 0
  }
  enum Source: String, Encodable { case human, agent, unverified }
  struct Result: Encodable {
    let referenceSource: Source
    let scope =
      "Fixed-input cleanup against supplied targets. Reference provenance must be reviewed separately."
    let strict, words: Accuracy.Score
    let rawStrictError: Double
    let formatExact: Matches
  }
  enum Invalid: Error { case trial, reference, key }

  static func score(_ trials: [Trial], _ answers: [Key], _ targets: [Target], source: Source) throws
    -> Result
  {
    let ids = Set(trials.map(\.id))
    guard answers.count == ids.count, Set(answers.map(\.id)) == ids,
      answers.allSatisfy({ $0.candidate == "a" || $0.candidate == "b" })
    else { throw Invalid.key }
    guard targets.count == ids.count, Set(targets.map(\.id)) == ids else { throw Invalid.reference }
    let keys = Dictionary(uniqueKeysWithValues: answers.map { ($0.id, $0.candidate) })
    let byID = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0) })
    var strict = Accuracy()
    var words = Accuracy()
    var rawErrors = 0
    var exact = Matches()
    // Order independent of the randomized positions, IDs and editor's file order.
    for trial in trials.sorted(by: { $0.input.utf8.lexicographicallyPrecedes($1.input.utf8) }) {
      guard let target = byID[trial.id], target.input == trial.input,
        !Metrics.words(target.clean).isEmpty
      else { throw Invalid.reference }
      let left = keys[trial.id] == "a" ? trial.a : trial.b
      let right = keys[trial.id] == "a" ? trial.b : trial.a
      let truth = target.clean
      if truth == left { exact.microphonia += 1 }
      if truth == right { exact.wispr += 1 }
      rawErrors += Metrics.distance(Metrics.words(truth, true), Metrics.words(trial.input, true))
      strict.compare(reference: truth, left: left, right: right, strict: true)
      words.compare(reference: truth, left: left, right: right, strict: false)
    }
    guard let punctuation = strict.summary, let normalized = words.summary,
      punctuation.clips == trials.count, normalized.clips == trials.count
    else { throw Invalid.reference }
    return Result(
      referenceSource: source, strict: punctuation, words: normalized,
      rawStrictError: Double(rawErrors) / Double(punctuation.referenceTokens), formatExact: exact)
  }

  static func main() {
    umask(0o077)
    let args = CommandLine.arguments
    func fail(_ message: String) -> Never {
      FileHandle.standardError.write(Data((message + "\n").utf8))
      exit(1)
    }
    guard args.count == 4 || (args.count == 5 && args[1] == "score"),
      ["prepare", "score"].contains(args[1]),
      let source = Source(rawValue: args.count == 5 ? args[4] : "unverified")
    else {
      fail(
        "Usage: bash Tools/text-score.sh prepare|score REVIEW_DIR TARGETS.json [human|agent|unverified]"
      )
    }
    let folder = URL(fileURLWithPath: args[2], isDirectory: true)
    let targets = URL(fileURLWithPath: args[3])
    let decoder = JSONDecoder()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    do {
      let trials = try decoder.decode(
        [Trial].self, from: Data(contentsOf: folder.appendingPathComponent("review.json")))
      // Use the same case and whitespace normalization as the import split.
      let uniqueInputs = Set(trials.map { Example(raw: $0.input, cleaned: "").key })
      guard !trials.isEmpty, trials.count == uniqueInputs.count,
        trials.count == Set(trials.map(\.id)).count,
        trials.allSatisfy({ !$0.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
      else { throw Invalid.trial }
      if args[1] == "prepare" {
        let blank = trials.map { Target(id: $0.id, input: $0.input, clean: "") }
        try encoder.encode(blank).write(to: targets, options: .withoutOverwriting)
        print("Prepared \(trials.count) private inputs. Fill every clean field independently.")
      } else {
        let answers = try decoder.decode(
          [Key].self, from: Data(contentsOf: folder.appendingPathComponent("key.json")))
        let refs = try decoder.decode([Target].self, from: Data(contentsOf: targets))
        let result = try score(trials, answers, refs, source: source)
        FileHandle.standardOutput.write(try encoder.encode(result))
        print()
      }
    } catch Invalid.key {
      fail("Missing, invalid or duplicate answer keys.")
    } catch Invalid.reference {
      fail(
        "Check that each original ID and input appears once and has a nonempty reference with words."
      )
    } catch {
      fail("Check trial files and permissions. Preparation requires a new target file.")
    }
  }
}
