import Foundation

/// The two changes of wording a model edit may make: replacing a misheard word with
/// one that sounds or is spelled like it, and dropping what the speaker took back.
/// Numbers, negations, conditions, names and identifiers are never touched here, and
/// Medical and Developer text additionally requires every word to survive.
enum WordRepairs {
  static func apply(_ edit: String, to input: String) -> String {
    guard SpeechRepairs.isProse(input) else { return input }
    let a = RewritePlan.words(input)
    let b = RewritePlan.words(edit)
    var changes = [(Range<String.Index>, String)]()
    var substitutions = 0
    var inSentence = 0
    var sentenceEnd = 0
    var i = 0
    var j = 0
    for (x, y) in RewritePlan.common(a, b) + [(a.count, b.count)] {
      defer { (i, j) = (x + 1, y + 1) }
      if i > sentenceEnd {
        if a[sentenceEnd..<i].contains(where: { $0.stop != nil }) { inSentence = 0 }
        sentenceEnd = i
      }
      guard i < x else { continue }
      if j == y {
        if let span = correction(i..<x, in: a, of: input) { changes.append((span, "")) }
      } else if x - i <= 3, y - j <= 2,
        misheard(i..<x, in: a, of: input, as: b[j..<y].map(\.word))
      {
        substitutions += 1
        inSentence += 1
        guard inSentence <= 2 else { return input }
        changes.append(
          (
            a[i].range.lowerBound..<a[x - 1].range.upperBound,
            String(edit[b[j].range.lowerBound..<b[y - 1].range.upperBound])
          ))
      }
    }
    guard substitutions <= max(2, a.count / 8) else { return input }
    var result = input
    for (range, text) in changes.reversed() { result.replaceSubrange(range, with: text) }
    return result
  }

  private static let protected: Set<String> = [
    "no", "not", "never", "none", "without", "unless", "if", "until", "before", "after",
    "whether", "while", "except", "only", "can", "could", "would", "should", "must", "shall",
    "will", "may", "might", "on", "off", "now", "zero", "one", "two", "three", "four", "five",
    "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "twenty", "thirty", "forty",
    "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand", "million", "half",
    "once", "twice", "daily", "weekly", "mg", "mcg", "ml", "units", "whose",
  ]
  private static let pronouns: Set<String> = [
    "i", "you", "he", "she", "it", "we", "they", "me", "him", "her", "us", "them", "my", "your",
    "his", "its", "our", "their",
  ]
  private static let homophones: Set<String> = [
    "your", "you're", "their", "there", "they're", "its", "it's", "to", "too", "then", "than",
    "weather", "whether",
  ]
  // Close in spelling, opposite in meaning.
  private static let opposites: [Set<String>] = [
    ["increase", "decrease"], ["include", "exclude"], ["enable", "disable"],
    ["import", "export"], ["ascending", "descending"], ["inbound", "outbound"],
    ["hypertension", "hypotension"], ["safe", "unsafe"], ["paid", "unpaid"],
  ]

  private static func misheard(
    _ span: Range<Int>, in words: [RewritePlan.Word], of input: String, as new: [String]
  ) -> Bool {
    let old = words[span].map(\.word)
    let all = old + new
    // "Weather" is commonly heard for "whether"; adding that one loses nothing.
    guard
      old == ["weather"] && new == ["whether"]
        || !all.contains(where: {
        protected.contains($0) || $0.contains(where: \.isNumber) || $0.hasSuffix("n't")
          || $0.hasSuffix("n’t")
      })
    else { return false }
    let plain = all.map { $0.replacingOccurrences(of: "’", with: "'") }
    if old.count == 1, new.count == 1 {
      let pair = Set(plain)
      if opposites.contains(pair) { return false }
      if pair.isSubset(of: pronouns), !pair.isSubset(of: homophones) { return false }
    }
    // A capital marks a name. After an article it is more likely a mishearing
    // ("a Jason file"); opening a sentence, only a homophone may change.
    for index in span {
      let spoken = input[words[index].range]
      guard spoken.first?.isUppercase == true, spoken != "I" else { continue }
      let opens = index == 0 || words[index - 1].stop != nil
      if opens {
        guard homophones.contains(words[index].word) else { return false }
      } else if !(index > 0 && ["a", "an", "the"].contains(words[index - 1].word)) {
        return false
      }
    }
    return close(letters(old), letters(new))
  }

  private static func letters(_ words: [String]) -> [Character] {
    words.joined().filter(\.isLetter).map { $0 }
  }

  private static func close(_ a: [Character], _ b: [Character]) -> Bool {
    let longest = max(a.count, b.count)
    let limit = longest <= 3 ? 1 : longest <= 8 ? 2 : 4
    let distance = distance(a, b)
    return distance <= limit || (distance <= 4 && sound(a) == sound(b))
  }

  // A rough consonant skeleton: enough to match "right" with "write".
  private static func sound(_ letters: [Character]) -> String {
    var text = String(letters)
    for (from, to) in [("wr", "r"), ("kn", "n"), ("gh", ""), ("ph", "f"), ("ck", "k"), ("c", "k")] {
      text = text.replacingOccurrences(of: from, with: to)
    }
    var result = String(text.prefix(1))
    for c in text.dropFirst() where !"aeiouyh".contains(c) && result.last != c { result.append(c) }
    return result
  }

  private static func distance(_ a: [Character], _ b: [Character]) -> Int {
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

  private static let cue = try! NSRegularExpression(
    pattern: #"(?i)[,.;] *(no,? wait|scratch that|I mean|or rather|make that|sorry|actually|no|wait)\b,?"#
  )
  private static let strong: Set<String> = [
    "no wait", "no, wait", "scratch that", "or rather", "make that",
  ]
  private static let negations: Set<String> = ["no", "not", "never", "without"]
  private static let days: Set<String> = [
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today",
    "tonight", "tomorrow",
  ]

  // The words the edit dropped, when they hold a spoken correction: what was taken
  // back, then the cue. A weak cue ("sorry", "no") also needs the speaker to restart
  // with an abandoned word, or to swap one number or day for another.
  private static func correction(
    _ span: Range<Int>, in words: [RewritePlan.Word], of input: String
  ) -> Range<String.Index>? {
    guard span.count <= 12, span.upperBound < words.count else { return nil }
    let dropped = words[span.lowerBound].range.lowerBound..<words[span.upperBound].range.lowerBound
    guard
      let match = cue.firstMatch(in: input, range: NSRange(dropped, in: input)),
      let found = Range(match.range, in: input),
      let spoken = Range(match.range(at: 1), in: input)
    else { return nil }
    let abandoned = span.filter { words[$0].range.upperBound <= found.lowerBound }.map {
      words[$0].word
    }
    let after = words.indices.filter { words[$0].range.lowerBound >= found.upperBound }
    guard let first = after.first else { return nil }
    let repair = after.prefix(max(abandoned.count, 4) + 2).map { words[$0].word }
    // A correction that loses a negation must restate it.
    func denies(_ word: String) -> Bool {
      negations.contains(word) || word.hasSuffix("n't") || word.hasSuffix("n’t")
    }
    guard !abandoned.contains(where: denies) || repair.contains(where: denies) else { return nil }
    let name = input[spoken].lowercased()
    if strong.contains(name) || name == "i mean" { return dropped }
    // What came before the dropped words may belong to the abandoned phrase too.
    let before = words[max(0, span.lowerBound - 3)..<span.lowerBound].map(\.word) + abandoned
    func number(_ word: String) -> Bool {
      word.first?.isNumber == true || (protected.contains(word) && !negations.contains(word))
    }
    let swapped =
      (abandoned.contains(where: number) && number(words[first].word))
      || (abandoned.contains(where: days.contains) && days.contains(words[first].word))
    return swapped || before.contains(words[first].word) ? dropped : nil
  }
}
