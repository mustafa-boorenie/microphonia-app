import Foundation

enum RewritePlan {
  static func parts(_ text: String, limit: Int = 2400) -> [String] {
    precondition(limit > 0)
    var remaining = text[...]
    var segments = [String]()
    while !remaining.isEmpty {
      let prefix = remaining.prefix(limit)
      var cut = prefix.endIndex
      if cut != remaining.endIndex {
        let tail = prefix.dropFirst(limit / 2)
        let boundary = tail.indices.last { index in
          ".!?".contains(remaining[index]) && remaining[remaining.index(after: index)].isWhitespace
        }
        if let last = tail.lastIndex(of: "\n") ?? boundary
          ?? prefix.lastIndex(where: \.isWhitespace)
        {
          cut = remaining.index(after: last)
        }
      }
      segments.append(String(remaining[..<cut]))
      remaining = remaining[cut...]
    }
    return segments
  }
  // Matching passages of an input and its proposed edit. A passage ends where both
  // texts end a sentence and no shared word crosses the cut, so one refused sentence
  // needn't discard the edits to the others. `gap` is the input whitespace after it.
  static func passages(_ input: String, _ edit: String) -> [(
    input: String, edit: String, gap: String
  )] {
    let a = words(input)
    let b = words(edit)
    let shared = common(a, b)
    var result = [(input: String, edit: String, gap: String)]()
    var start = input.startIndex
    var editStart = edit.startIndex
    var next = 0  // The first shared word after the current cut.
    var first = 0  // The first edit word that can still end a passage.
    for (index, word) in a.enumerated().dropLast() {
      guard let gap = word.stop else { continue }
      while next < shared.count, shared[next].0 <= index { next += 1 }
      let low = max(first, next > 0 ? shared[next - 1].1 : 0)
      let high = next < shared.count ? shared[next].1 : b.count - 1
      guard low < high, let cut = (low..<high).first(where: { b[$0].stop != nil }),
        let editGap = b[cut].stop
      else { continue }
      result.append(
        (
          String(input[start..<gap.lowerBound]), String(edit[editStart..<editGap.lowerBound]),
          String(input[gap])
        ))
      start = gap.upperBound
      editStart = editGap.upperBound
      first = cut + 1
    }
    result.append((String(input[start...]), String(edit[editStart...]), ""))
    return result
  }

  struct Word {
    let word: String
    let range: Range<String.Index>
    // The whitespace after the word, when it ends a sentence.
    var stop: Range<String.Index>?
  }

  // Index pairs of the longest common subsequence.
  static func common(_ a: [Word], _ b: [Word]) -> [(Int, Int)] {
    // Filled from the end so it can be walked forwards.
    var length = [Int](repeating: 0, count: (a.count + 1) * (b.count + 1))
    let width = b.count + 1
    for i in stride(from: a.count - 1, through: 0, by: -1) {
      for j in stride(from: b.count - 1, through: 0, by: -1) {
        length[i * width + j] =
          a[i].word == b[j].word
          ? length[(i + 1) * width + j + 1] + 1
          : max(length[(i + 1) * width + j], length[i * width + j + 1])
      }
    }
    var shared = [(Int, Int)]()
    var i = 0
    var j = 0
    while i < a.count, j < b.count {
      if a[i].word == b[j].word {
        shared.append((i, j))
        i += 1
        j += 1
      } else if length[(i + 1) * width + j] >= length[i * width + j + 1] {
        i += 1
      } else {
        j += 1
      }
    }
    return shared
  }

  static func words(_ text: String) -> [Word] {
    var result = [Word]()
    var index = text.startIndex
    while index < text.endIndex {
      guard text[index].isLetter || text[index].isNumber else {
        if ".!?\n".contains(text[index]) && !result.isEmpty {
          var end = text.index(after: index)
          while end < text.endIndex, text[end].isWhitespace { end = text.index(after: end) }
          let space = text[index].isNewline ? index : text.index(after: index)
          if space < end { result[result.count - 1].stop = space..<end }
          index = end
        } else {
          index = text.index(after: index)
        }
        continue
      }
      let end =
        text[index...].firstIndex { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }
        ?? text.endIndex
      result.append(Word(word: text[index..<end].lowercased(), range: index..<end))
      index = end
    }
    return result
  }

  static func literal(_ text: String) -> Bool {
    text.range(
      of: #"^(?:https?://\S+|[\w.+-]+@[\w.-]+|[/~]\S*)$"#,
      options: .regularExpression) != nil
  }
  static func accepts(_ text: String, for raw: String, examples: [String]) -> Bool {
    let new = Clean.tokens(text).subtracting(Clean.tokens(raw))
    guard !examples.contains(where: { !new.isDisjoint(with: Clean.tokens($0)) }) else {
      return false
    }
    return Clean.safe(text, for: raw)
  }
}

struct RunStats {
  let engine: String
  let speech, cleanup, delivery, total: Double
  static func percentile(_ values: [Double], _ p: Double) -> Double? {
    guard !values.isEmpty, (0...1).contains(p) else { return nil }
    return values.sorted()[max(0, Int(ceil(Double(values.count) * p)) - 1)]
  }
}

extension Library {
  var speechVocabulary: [String] { vocabulary(for: style) }
  func vocabulary(for style: Style) -> [String] {
    Array(
      terms.lazy.filter { $0.applies(to: style) }.compactMap(\.spelling).filter {
        $0.count <= 80 && !$0.contains("@") && !$0.contains(where: \.isNewline)
      }.prefix(100))
  }
}

enum DeveloperVocabulary {
  // Keep ambiguous names like Railway, Cursor and Docker out of general prose.
  // Include high-frequency negative contractions whose glottalized final "t" is
  // often dropped in American English speech recognition.
  static let common = [
    "Microphonia", "SQL", "Cloudflare", "GitHub", "GitLab", "Tailscale", "ChatGPT", "OpenAI",
    "can't", "won't", "don't", "didn't", "couldn't", "wouldn't", "shouldn't", "isn't", "aren't",
  ]
  private static let technical = [
    "Railway", "Vercel", "Supabase", "Netlify", "Firebase", "Heroku", "DigitalOcean",
    "AWS", "Azure", "GCP", "CloudFront", "Cloud Run", "R2", "S3", "Route 53",
    "Docker", "Kubernetes", "Terraform", "Ansible", "nginx", "localhost", "webhook",
    "PostgreSQL", "Postgres", "MySQL", "SQLite", "Redis", "MongoDB", "Prisma", "GraphQL",
    "TypeScript", "JavaScript", "Node.js", "Next.js", "React", "Vue", "Svelte", "Tailwind CSS",
    "SwiftUI", "Swift", "Python", "Rust", "Golang", "FastAPI", "Django", "Xcode", "VS Code",
    "Cursor", "Codex", "Claude Code", "Anthropic", "Gemini", "Copilot", "Ollama",
    "Git", "pull request", "merge conflict", "rebase", "commit", "repository", "branch",
    "CI/CD", "GitHub Actions", "environment variables", "deployment", "rollback", "migration",
    "API", "SDK", "CLI", "DNS", "HTTPS", "SSL", "TLS", "SSH", "OAuth", "JSON", "YAML",
    "npm", "pnpm", "Homebrew", "zsh", "Bash", "curl", "kubectl", "Dockerfile", "Makefile",
  ]

  static func hints(_ personal: [String], style: Style, coding: Bool) -> [String] {
    guard style != .verbatim, style != .medical else { return personal }
    var seen = Set<String>()
    var result: [String] = []
    for group in [personal, common, coding || style == .developer ? technical : []] {
      for term in group where seen.insert(term.lowercased()).inserted {
        result.append(term)
        if result.count == 100 { return result }
      }
    }
    return result
  }
}

// Stable codes for CLI reports. Never include raw framework errors or user text.
enum CleanupReadiness: String, Codable, Sendable {
  case available, disabled, missingDownload, deviceNotEligible, appleIntelligenceNotEnabled,
    modelNotReady, unknown

  var fallback: String? {
    switch self {
    case .available: return nil
    case .disabled: return "Rules"
    default: return "Rules (model unavailable)"
    }
  }
  var guidance: String {
    switch self {
    case .available: return "apple intelligence is available. test a sample to check generation."
    case .missingDownload:
      return "download openwhispr on this device. basic cleanup works while you wait."
    case .disabled: return "basic cleanup selected. turn on the language model for ai edits."
    case .deviceNotEligible:
      return "apple reports this device is ineligible. check device and os support."
    case .appleIntelligenceNotEnabled:
      return
        "turn on apple intelligence in apple intelligence & siri. check that siri and the device use the same supported language."
    case .modelNotReady:
      return
        "the local model is not ready. connect to power and wi-fi, allow the download to finish, then test again."
    case .unknown:
      return
        "apple did not provide a recognized reason. check apple intelligence & siri and test again."
    }
  }
}

struct CleanupProbe: Encodable, Sendable {
  let state: CleanupReadiness
  let engine: String
  var usedModel: Bool { engine == "Apple Intelligence" || engine == OpenWhispr.name }
  var detail: String {
    if state != .available { return state.guidance }
    switch engine {
    case "Apple Intelligence", OpenWhispr.name:
      return "\(engine.lowercased()) generated the sample and its edit passed the checks."
    case "Rules (guard)":
      return "the model responded. safety checks rejected the edit, so basic cleanup was used."
    case "Rules (model error)": return "the model reported ready but generation failed. try again."
    default: return "the sample did not use model output."
    }
  }
}

enum SpeechSample {
  static let prompt = "Please move my meeting with Alex to Friday morning."
  static func strictTokens(_ text: String) -> [String] {
    var out = [String]()
    var word = ""
    for c in text {
      if c.isLetter || c.isNumber {
        word.append(c)
        continue
      }
      if !word.isEmpty {
        out.append(word)
        word = ""
      }
      if !c.isWhitespace { out.append(String(c)) }
    }
    if !word.isEmpty { out.append(word) }
    return out
  }

  static func words(_ text: String) -> [String] {
    text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
  }
  static func edits(_ reference: String, _ output: String) -> Int {
    distance(words(reference), words(output))
  }
}

extension SpeechSample {
  static func distance(_ a: [String], _ b: [String]) -> Int {
    var row = Array(0...b.count)
    for (i, x) in a.enumerated() {
      var diagonal = row[0]
      row[0] = i + 1
      for (j, y) in b.enumerated() {
        let old = row[j + 1]
        row[j + 1] = min(old + 1, row[j] + 1, diagonal + (x == y ? 0 : 1))
        diagonal = old
      }
    }
    return row[b.count]
  }
}
