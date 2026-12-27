import Foundation

// Derived from the local history. No copy of the profile or phrase index is persisted.
struct ActivitySummary: Sendable {
  struct Day: Identifiable, Sendable {
    let id: Date
    let words: Int
  }
  struct Destination: Identifiable, Sendable {
    let name: String
    let count: Int
    var id: String { name }
  }

  let wordCount, noteCount, streak, knownDestinations, recordings: Int
  let week: [Day]
  let destinations: [Destination]
  let wordsPerMinute: Int?
  let catchphrase, commonWord, correction: String?
  let profile, observation: String

  init(_ db: Library, now: Date = Date(), calendar: Calendar = .current) {
    let today = calendar.startOfDay(for: now)
    var days = [Date: Int]()
    var apps = [String: Int]()
    var styles = [String: Int]()
    var words = [String: Int]()
    var phrases = [String: Int]()
    var corrections = [String: Int]()
    var total = 0
    var timed = 0
    var duration = 0.0
    let skip = Set(
      "that this with have from about would there what they could just think want going like please your should when these then their really into were know"
        .split(separator: " ").map(String.init))
    for entry in db.history {
      let tokens = SpeechSample.words(entry.raw)
      let day = calendar.startOfDay(for: entry.date)
      days[day, default: 0] += tokens.count
      total += tokens.count
      if let app = entry.destination, !app.isEmpty { apps[app, default: 0] += 1 }
      if let style = entry.dictatedStyle { styles[style.rawValue, default: 0] += 1 }
      if let correction = entry.correctedWord { corrections[correction, default: 0] += 1 }
      if let elapsed = entry.seconds, elapsed.isFinite, elapsed >= 0.5 {
        timed += tokens.count
        duration += elapsed
      }
      // One vote per recording prevents a single repetitive note from defining a habit.
      var used = Set<String>()
      for i in tokens.indices {
        let token = tokens[i]
        if token.count >= 4 && !skip.contains(token) && token.allSatisfy(\.isLetter) {
          words[token, default: 0] += 1
        }
        if i >= 2 {
          let triple = tokens[(i - 2)...i]
          if triple.allSatisfy({ $0.allSatisfy(\.isLetter) }) {
            used.insert(triple.joined(separator: " "))
          }
        }
      }
      for phrase in used { phrases[phrase, default: 0] += 1 }
    }
    func top(_ counts: [String: Int], minimum: Int) -> String? {
      let best = counts.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }
      guard let best, best.value >= minimum else { return nil }
      return best.key
    }
    catchphrase = top(phrases, minimum: 3)
    commonWord = top(words, minimum: 3)
    correction = top(corrections, minimum: 2)
    wordCount = total
    recordings = db.history.count
    noteCount = db.notes.filter { !$0.deleted }.count
    wordsPerMinute = duration > 0 ? Int((60 * Double(timed) / duration).rounded()) : nil
    destinations = apps.map { Destination(name: $0.key, count: $0.value) }.sorted {
      $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count
    }
    knownDestinations = apps.values.reduce(0, +)
    func day(_ offset: Int) -> Date {
      calendar.date(byAdding: .day, value: offset, to: today) ?? today
    }
    week = (-6...0).map { Day(id: day($0), words: days[day($0)] ?? 0) }
    var run = 0
    let first = days[today] == nil ? -1 : 0
    while run < days.count && days[day(first - run)] != nil { run += 1 }
    streak = run
    let average = total / max(1, db.history.count)
    let favorite = top(styles, minimum: 3)
    if db.history.count < 3 {
      profile = "finding your voice."
      observation =
        "save three dictations to see how you use your voice. your profile updates here on this device."
    } else {
      switch favorite {
      case Style.developer.rawValue: profile = "technical writer."
      case Style.medical.rawValue: profile = "clinical note taker."
      case Style.research.rawValue: profile = "researcher."
      case Style.prompt.rawValue: profile = "prompt writer."
      default:
        profile =
          average < 25 ? "quick thinker." : (average < 80 ? "conversationalist." : "storyteller.")
      }
      let pattern =
        average < 25
        ? "you tend to capture short thoughts."
        : (average < 80
          ? "you tend to work through one idea at a time."
          : "you tend to talk through longer ideas.")
      let mode = favorite.map { " your most used style is \($0.lowercased())." } ?? ""
      observation =
        "\(pattern) you average \(average) words per dictation across \(days.count) active days.\(mode)"
    }
  }
}

extension Note {
  // Recognizers trim a clip. Preserve the surrounding layout when rewriting a typed draft.
  static func preservingMargins(of draft: String, around result: String) -> String {
    let body = result.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty, draft != result else { return draft }
    let leading = draft.prefix(while: \.isWhitespace)
    let trailing = draft.reversed().prefix(while: \.isWhitespace).reversed()
    return String(leading) + body + String(trailing)
  }

  private var lines: [String] {
    body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter {
      !$0.isEmpty
    }
  }
  var headline: String {
    guard let first = lines.first else { return "untitled." }
    return first.count > 85 ? String(first.prefix(82)) + "…" : first
  }
  var preview: String {
    let all = lines
    let rest = all.dropFirst().joined(separator: " ")
    guard let first = all.first, first.count > 85 else { return rest }
    return String(first.dropFirst(82)) + " " + rest
  }
  static func recents(_ notes: [Note], query: String) -> [Note] {
    let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return notes.filter {
      !$0.deleted && (search.isEmpty || $0.body.localizedCaseInsensitiveContains(search))
    }
    .sorted { $0.modified > $1.modified }
  }
}
