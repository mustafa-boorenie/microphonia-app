import Foundation

#if os(Linux)
  import Glibc
#else
  import Darwin
#endif

// Text-only microbenchmark. No audio, model inference, I/O or delivery in timed region.
@main enum RulesBench {
  static func main() throws {
    var library = Library()
    let args = CommandLine.arguments
    guard args.count == 2 || (args.count == 3 && args[2] == "dev") else {
      print("Usage: RulesBench dictations.json [dev]")
      exit(1)
    }
    let source = URL(fileURLWithPath: args[1])
    try library.importJSON(Data(contentsOf: source))
    let inputs = library.examples.filter { args.count == 2 || !$0.holdout }.map(\.raw)
    guard !inputs.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    var elapsed = [Double]()
    var bytes = 0
    for run in 0...10 {
      for input in inputs {
        let start = DispatchTime.now().uptimeNanoseconds
        let result = OpenWhispr.basicEdit(input, style: .natural, library: library).text
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        bytes += result.utf8.count
        if run != 0 { elapsed.append(ms) }
      }
    }
    elapsed.sort()
    var usage = rusage()
    #if os(Linux)
      let status = getrusage(Int32(RUSAGE_SELF.rawValue), &usage)
      let divisor = 1024.0
    #else
      let status = getrusage(RUSAGE_SELF, &usage)
      let divisor = 1048576.0
    #endif
    print("Timed cases \(elapsed.count), emitted bytes including warmup \(bytes)")
    print("Rules ms p50 \(elapsed[(elapsed.count-1)/2]) p95 \(elapsed[(95*elapsed.count-1)/100])")
    if status == 0 { print("Runner peak RSS MiB \(Double(usage.ru_maxrss)/divisor)") }
  }
}
