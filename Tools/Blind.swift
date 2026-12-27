import Foundation

@main enum Blind {
  struct Trial: Codable {
    let id: Int
    let input, a, b: String
  }
  struct Key: Codable {
    let id: Int
    let candidate: String
    let engine: String
    let milliseconds: Double
    let availability: CleanupReadiness?
  }
  #if LOCAL_CLEANUP
    private static func prepareModel(install: Bool) async {
      func fail(_ message: String) -> Never {
        let guidance =
          "\(message)\nRun bash Tools/blind.sh --install-openwhispr to install and test it.\n"
        FileHandle.standardError.write(Data(guidance.utf8))
        exit(1)
      }
      do {
        if ModelStore.installed {
          do {
            try ModelStore.verify(ModelStore.file)
            if install { print("Using the verified OpenWhispr model already on this Mac.") }
            return
          } catch ModelStore.Failure.integrity {
            if !install { fail("The installed OpenWhispr model has the wrong checksum.") }
            print("Replacing the damaged OpenWhispr model.")
          }
        }
        guard install else { fail("OpenWhispr is missing or incomplete on this Mac.") }
        print(
          "Downloading OpenWhispr (529 MB) from Hugging Face and verifying its SHA-256 checksum…")
        try await ModelStore.download()
        print("OpenWhispr installed and verified.")
      } catch let error as ModelStore.Failure {
        fail(error.localizedDescription)
      } catch is URLError {
        fail("Could not download OpenWhispr. Check your connection to Hugging Face.")
      } catch {
        fail(
          "Could not access the OpenWhispr model. Check free space and Application Support permissions."
        )
      }
    }
  #endif
  static func main() async throws {
    let args = CommandLine.arguments
    #if LOCAL_CLEANUP
      let install = args.count == 2 && args[1] == "--install-openwhispr"
      await prepareModel(install: install)
      let model = ModelStore.file
      if install || (args.count == 2 && args[1] == "--check") {
        let test = await OpenWhispr.edit(
          "Um, please send the draft on Friday.", style: .natural, library: Library()
        ) {
          try await LocalDecoder.shared.generate($0, model: model)
        }
        print("Sample cleanup    " + test.engine)
        print(CleanupProbe(state: .available, engine: test.engine).detail)
        if test.engine != OpenWhispr.name { exit(1) }
        var sample = Library()
        sample.terms = [
          Term(
            phrase: "e g f r", replacement: "eGFR", enabled: true, inline: true, scope: .medical),
          Term(
            phrase: "type script", replacement: "TypeScript", enabled: true, inline: true,
            scope: .developer),
        ]
        for (style, input, required) in [
          (
            Style.medical, "Um, check e g f r before continuing metformin 500 mg daily.",
            ["eGFR", "metformin", "500 mg", "daily"]
          ),
          (
            .medical, "The patient denies fever and is taking 0.5 mg daily.",
            ["denies fever", "0.5 mg"]
          ),
          (
            .developer, "Um, use type script and keep the client_id field unchanged.",
            ["TypeScript", "client_id"]
          ),
          (
            .developer, "Run git push --dry-run in /tmp/source",
            ["git push --dry-run", "/tmp/source"]
          ),
        ] {
          let result = await OpenWhispr.edit(input, style: style, library: sample) {
            try await LocalDecoder.shared.generate($0, model: model)
          }
          let preserved = required.allSatisfy { result.text.contains($0) }
          print(
            "\(style.rawValue) · \(result.engine) · "
              + (preserved ? "terms preserved" : "check failed"))
          if !preserved { exit(1) }
        }
        return
      }
    #elseif APPLE_CLEANUP
      if args.count == 2 && args[1] == "--check" {
        let test = await SpeechEngine.testCleanup()
        print("Apple model state  " + test.state.rawValue)
        print("Sample cleanup    " + test.engine)
        print(test.detail)
        return
      }
    #endif
    precondition(args.count == 4 && ["dev", "holdout", "all"].contains(args[2]))
    var library = Library()
    #if APPLE_CLEANUP
      library.cleanup = .apple
    #elseif LOCAL_CLEANUP
      if ProcessInfo.processInfo.environment["CLEANUP"] == "automatic" {
        library.naturalCleanup = .automatic
      }
    #endif
    try library.importJSON(Data(contentsOf: URL(fileURLWithPath: args[1])))
    let dir = URL(fileURLWithPath: args[3], isDirectory: true)
    let cases = library.examples.filter { args[2] == "all" || $0.holdout == (args[2] == "holdout") }
    guard !cases.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    var trials = [Trial]()
    var keys = [Key]()
    var identifiers = Set<Int>()
    for item in cases.shuffled() {
      let start = DispatchTime.now().uptimeNanoseconds
      #if LOCAL_CLEANUP
        let (candidate, engine) = await OpenWhispr.edit(item.raw, style: .natural, library: library)
        {
          try await LocalDecoder.shared.generate($0, model: model)
        }
        let availability: CleanupReadiness? = engine == "Rules" ? .disabled : .available
      #elseif APPLE_CLEANUP
        let (candidate, engine, availability) = await SpeechEngine.rewriteMeasured(
          item.raw, style: .natural, library: library)
      #else
        let (candidate, engine) = OpenWhispr.basicEdit(item.raw, style: .natural, library: library)
        let availability: CleanupReadiness? = engine == "Rules" ? .disabled : nil
      #endif
      let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
      let first = Bool.random()
      var id: Int
      repeat {
        id = Int.random(in: 1...9_007_199_254_740_991)
      } while !identifiers.insert(id).inserted
      trials.append(
        Trial(
          id: id, input: item.raw, a: first ? candidate : item.cleaned,
          b: first ? item.cleaned : candidate))
      keys.append(
        Key(
          id: id, candidate: first ? "a" : "b", engine: engine, milliseconds: ms,
          availability: availability))
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try encoder.encode(keys).write(
      to: dir.appendingPathComponent("key.json"), options: .withoutOverwriting)
    try encoder.encode(trials).write(
      to: dir.appendingPathComponent("review.json"), options: .withoutOverwriting)
    print("Generated \(keys.count) cases. Give only review.json to a fresh evaluator.")
  }
}
