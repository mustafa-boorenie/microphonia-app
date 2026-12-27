// Synthetic OpenWhispr decoder benchmark. From the repository root on a Mac with the model installed,
// run these lines in Bash. Alternate builds in fresh processes and compare outputs as well as times.
//   source Tools/local-model.sh
//   work=$(mktemp -d)
//   compile_openwhispr Tools/DecoderBench.swift -o "$work/decoder" && "$work/decoder"
// On Linux, compile Core/*.swift, Decoder.swift and this file against llama.cpp b13714.
// Pass the verified local model path as the only argument. Linux skips the Apple integrity check.
import Foundation

#if os(Linux)
  import Glibc
#else
  import Darwin
#endif

@main enum DecoderBench {
  static func main() async throws {
    #if os(Linux)
      guard CommandLine.arguments.count == 2 else {
        print("Usage: decoder verified-model.gguf")
        exit(1)
      }
      let model = URL(fileURLWithPath: CommandLine.arguments[1])
    #else
      guard ModelStore.installed else {
        print("Install OpenWhispr in Settings first.")
        exit(1)
      }
      let model = ModelStore.file
    #endif

    let decoder = LocalDecoder.shared
    let plain = Library()
    var hints = Library()
    // Exercise multiple prompt batches with a short expected generation.
    hints.terms = (0..<60).map { Term(phrase: "VR-\($0)", enabled: true) }
    hints.instructions[Style.natural.rawValue] =
      "Keep these identifiers as written. " + (0..<35).map { "BA-\($0)" }.joined(separator: " ")
    let short = "please open the window"
    let cases = [
      ("first", short, plain),
      ("correction", "um I think the train leaves at nine no wait at ten on Friday", plain),
      ("longPrompt", "send the report on Tuesday", hints),
      ("repeat", short, plain),
    ]
    var first: String?
    for (name, text, library) in cases {
      guard let prompt = OpenWhispr.prompt(text, style: .natural, library: library) else {
        exit(1)
      }
      let start = ProcessInfo.processInfo.systemUptime
      let output = try await decoder.generate(prompt, model: model)
      let seconds = ProcessInfo.processInfo.systemUptime - start
      print(name, seconds, output.debugDescription)
      guard !output.isEmpty, name != "repeat" || output == first else {
        print("Empty or inconsistent generation")
        exit(1)
      }
      if name == "first" { first = output }
    }
    await decoder.unload()

    var usage = rusage()
    #if os(Linux)
      let status = getrusage(Int32(RUSAGE_SELF.rawValue), &usage)
      let divisor = 1024.0
    #else
      let status = getrusage(RUSAGE_SELF, &usage)
      let divisor = 1048576.0
    #endif
    if status == 0 { print("Runner peak RSS MiB", Double(usage.ru_maxrss) / divisor) }
  }
}
