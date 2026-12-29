import Foundation

enum SpeechLanguage: String, CaseIterable, Sendable {
  case automatic = "auto"
  case english = "en-US"
  case spanish = "es-ES"
  case arabic = "ar-SA"

  static let spoken = allCases.filter { $0 != .automatic }
  var allowsEnglishStyle: Bool { self == .english || self == .automatic }
  var code: String { String(rawValue.prefix(2)) }

  // Short names and interjections don't always give the detector enough evidence.
  func resolved(code: String?, previous: SpeechLanguage) -> SpeechLanguage {
    guard self == .automatic else { return self }
    if let code, let match = Self.spoken.first(where: { $0.code == code }) { return match }
    return previous == .automatic ? .english : previous
  }

  var label: String {
    switch self {
    case .automatic: "auto."
    case .english: "english."
    case .spanish: "español."
    case .arabic: "العربية."
    }
  }
}

enum Style: String, CaseIterable, Codable {
  case natural = "Natural"
  case developer = "Developer"
  case prompt = "AI Prompt"
  case medical = "Medical"
  case research = "Research"
  case professional = "Professional"
  case casual = "Casual"
  case veryCasual = "Very Casual"
  case notes = "Smart Notes"
  case verbatim = "Verbatim"
  case custom = "Custom"
  // The name on screen. The raw value stays stored in existing libraries.
  var label: String { rawValue.lowercased() + "." }
  var instruction: String {
    switch self {
    case .natural:
      return "Keep conversational phrasing. Remove only obvious fillers and false starts."
    case .developer: return "Keep identifiers, casing and paths intact. Group implementation steps."
    case .prompt: return "Group objectives, constraints and requests without adding requirements."
    case .medical:
      return "Preserve terminology, uncertainty, negations, units and dosages exactly. Never infer."
    case .research: return "Separate questions and criteria. Keep citations and qualifications."
    case .professional:
      return "Use concise professional prose. Do not invent greetings or signatures."
    case .casual, .veryCasual: return "Keep a relaxed conversational tone and contractions."
    case .notes: return "Group related ideas under short headings and bullet explicit action items."
    case .verbatim: return "Return the input exactly."
    case .custom: return "Follow my writing preferences."
    }
  }
}
struct Example: Codable, Identifiable {
  var id = UUID()
  var raw: String
  var cleaned: String
  var approved = false
  var holdout = false
  var personal = false
  var key: String { raw.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
struct Term: Codable, Identifiable {
  var id = UUID()
  var phrase: String
  var replacement: String?
  var enabled = false
  // Missing on previous libraries and imports. Whole-utterance snippets stay private.
  var inline: Bool?
  var scope: Style?

  func applies(to style: Style) -> Bool {
    enabled && style != .verbatim && (scope == nil || scope == style)
  }

  var spelling: String? {
    guard enabled, !phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }
    if let replacement {
      guard inline == true, !replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        replacement.count <= 80, !replacement.contains(where: \.isNewline)
      else { return nil }
      return replacement
    }
    return phrase
  }
}
struct Note: Codable, Identifiable, Equatable {
  var id = UUID()
  var body: String
  var modified = Date()
  var revision = UUID()
  var deleted = false
  mutating func update(_ value: String, delete: Bool = false) {
    body = value
    modified = Date()
    revision = UUID()
    deleted = delete
  }
}
struct Entry: Codable, Identifiable {
  var id: UUID
  var raw: String
  var text: String
  var date = Date()
  var pending = false
  var destination: String?
  var dictatedStyle: Style?
  var seconds: Double?
  var correctedWord: String?
  var cleanupEngine: String?
}
enum NaturalCleanup: String, CaseIterable {
  case model = "openwhispr."
  case automatic = "automatic."
  case basic = "basic."
}

struct Library: Codable {
  var notes = [Note]()
  var history = [Entry]()
  var examples = [Example]()
  var terms = [Term]()
  var instructions = [String: String]()
  var style = Style.veryCasual
  var appStyles = [String: Style]()
  var useAI = true
  // The optional flag keeps old libraries decodable. A custom style guide
  // always uses the selected engine, even when the style is Natural.
  var basicForNatural: Bool?
  var automaticForNatural: Bool?
  var naturalCleanup: NaturalCleanup {
    get {
      if basicForNatural == true { return .basic }
      return automaticForNatural == true ? .automatic : .model
    }
    set {
      basicForNatural = newValue == .basic
      automaticForNatural = newValue == .automatic
    }
  }
  func cleanupEngine(for style: Style) -> CleanupEngine {
    if cleanup == .openWhispr, naturalCleanup == .basic,
      style == .natural, instructions[style.rawValue] == nil
    {
      return .rules
    }
    return cleanup
  }
  #if APP_STORE && os(iOS)
    // An unset engine follows local availability. Pairing alone never selects a Mac.
    var cleanupSelection: CleanupEngine?
  #else
    var cleanupSelection: CleanupEngine? = .openWhispr
  #endif
  var cleanup: CleanupEngine {
    get { cleanupSelection ?? (useAI ? .apple : .rules) }
    set {
      cleanupSelection = newValue
      useAI = newValue != .rules
    }
  }
  var host = ""
  var receipts = [UUID: Date]()

  mutating func importJSON(_ data: Data) throws {
    struct Pair: Decodable { let raw, cleaned: String }
    struct Word: Decodable {
      let phrase: String
      let replacement: String?
    }
    let decoder = JSONDecoder()
    if let pairs = try? decoder.decode([Pair].self, from: data) {
      var seen = Set(examples.map(\.key))
      var buckets = [[Example](), [Example]()]
      for p in pairs {
        let item = Example(raw: p.raw, cleaned: Clean.plain(p.cleaned))
        guard !item.key.isEmpty, !item.cleaned.isEmpty, seen.insert(item.key).inserted else {
          continue
        }
        buckets[item.raw == item.cleaned ? 0 : 1].append(item)
      }
      for var bucket in buckets {
        for i in bucket.indices where i % 5 == 2 { bucket[i].holdout = true }
        examples += bucket
      }
    } else {
      for word in try decoder.decode([Word].self, from: data) {
        guard !word.phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !terms.contains(where: { $0.phrase == word.phrase })
        else { continue }
        terms.append(Term(phrase: word.phrase, replacement: word.replacement))
      }
    }
  }

  static func suggestion(before: String, after: String) -> String? {
    let old = before.split(whereSeparator: \.isWhitespace)
    let new = after.split(whereSeparator: \.isWhitespace)
    guard old.count == new.count else { return nil }
    let changes = zip(old, new).filter { $0 != $1 }
    guard changes.count == 1, let change = changes.first else { return nil }
    let term = String(change.1).trimmingCharacters(in: .punctuationCharacters)
    guard term.count > 2, term.allSatisfy({ $0.isLetter || $0 == "-" }) else { return nil }
    return term
  }
  // Offer an alias only when a correction joins the same letters, e.g. "e g f r" → "eGFR".
  // A change of word, amount or clinical meaning is never learned as a global replacement.
  static func pronunciation(before: String, after: String) -> Term? {
    func words(_ text: String) -> [String] {
      text.split(whereSeparator: \.isWhitespace).map {
        $0.trimmingCharacters(in: CharacterSet(charactersIn: ",.!?;:"))
      }
    }
    let old = words(before)
    let new = words(after)
    let difference = old.count - new.count
    guard (1...7).contains(difference),
      let start = new.indices.first(where: { old[$0].lowercased() != new[$0].lowercased() })
    else { return nil }
    let spoken = old[start...start + difference]
    let spelling = new[start]
    guard (2...48).contains(spelling.count), spelling.allSatisfy(\.isLetter),
      spoken.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isLetter) }),
      spoken.joined().lowercased() == spelling.lowercased(),
      old.dropFirst(start + difference + 1).map({ $0.lowercased() })
        == new.dropFirst(start + 1).map({ $0.lowercased() })
    else { return nil }
    return Term(phrase: spoken.joined(separator: " "), replacement: spelling, inline: true)
  }

  func relevant(_ input: String) -> [Example] {
    let words = Clean.tokens(input)
    return examples.filter { $0.approved && !$0.holdout }.compactMap { item -> (Example, Double)? in
      let other = Clean.tokens(item.raw)
      let common = words.intersection(other).count
      guard common > 0 else { return nil }
      return (item, Double(common) / Double(words.union(other).count))
    }.sorted { $0.1 > $1.1 }.prefix(3).map { $0.0 }
  }

  func snippet(_ raw: String, style: Style = .natural) -> String? {
    let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !input.isEmpty else { return nil }
    return terms.first {
      $0.applies(to: style) && $0.inline != true && $0.replacement != nil
        && input.caseInsensitiveCompare($0.phrase) == .orderedSame
    }?.replacement
  }

  func substitute(_ raw: String, style: Style = .natural) -> String {
    if let expanded = snippet(raw, style: style) { return expanded }
    let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    // Match once against the original. Longer aliases win and expansions are never re-expanded.
    let entries = terms.filter { $0.applies(to: style) && $0.spelling != nil }.sorted {
      $0.phrase.count > $1.phrase.count
    }
    guard !entries.isEmpty else { return input }
    let phrases = entries.map { NSRegularExpression.escapedPattern(for: $0.phrase) }
    let pattern =
      #"(?i)(?<![\p{L}\p{N}_])(?:"# + phrases.joined(separator: "|") + #")(?![\p{L}\p{N}_])"#
    guard let matcher = try? NSRegularExpression(pattern: pattern) else { return input }
    let result = NSMutableString(string: input)
    for match in matcher.matches(in: input, range: NSRange(input.startIndex..., in: input))
      .reversed()
    {
      let spoken = result.substring(with: match.range)
      if let word = entries.first(where: {
        $0.phrase.caseInsensitiveCompare(spoken) == .orderedSame
      })?.spelling {
        result.replaceCharacters(in: match.range, with: word)
      }
    }
    return result as String
  }
  // Exchange complete revisions. Concurrent edits create a separate retrievable note.
  mutating func merge(_ incoming: [Note], baseline: [UUID: UUID]) {
    for other in incoming {
      guard let i = notes.firstIndex(where: { $0.id == other.id }) else {
        notes.append(other)
        continue
      }
      let local = notes[i]
      if local.revision == other.revision || baseline[local.id] == other.revision { continue }
      if baseline[local.id] != local.revision && local.body != other.body && !local.deleted {
        if !notes.contains(where: { $0.id == local.revision }) {
          notes.append(
            Note(id: local.revision, body: "Conflict copy\n" + local.body, revision: local.revision)
          )
        }
      }
      notes[i] = other
    }
  }
}
enum Clean {
  static func plain(_ text: String) -> String {
    var result = text
    for (pattern, sub) in [
      ("(?i)<li>", "\n• "), ("(?i)</?(?:ul|ol|li)>", ""), ("(?i)<br\\s*/?>", "\n"),
      ("\n{3,}", "\n\n"),
    ] {
      result = result.replacingOccurrences(of: pattern, with: sub, options: .regularExpression)
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
  }
  static func tokens(_ text: String) -> Set<String> {
    Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
  }
  // Compile once. No language model or network is needed for these transformations.
  private static let numberWords =
    "one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety"
  // Removing the pause in "one hundred, um, twenty" can create a new
  // quantity. Keep the original when we cannot tell which amount was meant.
  private static let quantity =
    #"(?:\d+|zero|hundred|thousand|million|billion|"# + numberWords + ")"
  private static let quantityPause = try! NSRegularExpression(
    pattern: #"(?i)\b"# + quantity
      + #"(?:[, \t]+(?:um+|uh+|erm+|ehm+|you +know))+[, \t]+(?:and +)?[$£€+−-]?\.?"#
      + quantity + #"\b"#)

  private static func ambiguousQuantity(_ text: String) -> Bool {
    quantityPause.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }

  // "Like" can qualify an estimate. Keep the hedge even when the speaker
  // pauses before the quantity or uses "like" elsewhere in the same sentence.
  private static let estimate =
    #"(?:an? +)?(?:[$£€+−-]?(?:\d|\.\d)|(?:few|couple|dozen|half|third|quarter|eighth|second|minute|hour|day|week|month|year|decade|dollar|mile|meter|gram|liter|hundred|thousand|million|billion)s?\b"#
    + #"|(?:zero|"# + numberWords + #"|several)\b)"#
  private static let likeAction =
    #"(?:and|or|then|share|follow|subscribe|comment|repost|save|bookmark)\b"#
  private static let edits: [(NSRegularExpression, String)] = [
    (#"\b(Dr|Mr|Mrs|Ms|Prof)\. like (?=\p{Lu}\p{Ll})"#, "$1. "),
    // Treat line breaks as commands only at boundaries or when doubled.
    (#"(?i) +colon(?= +new (?:line|paragraph)\b)"#, ":"),
    (#"(?i) +new line[, ]+new line[.,]? +"#, "\n\n"),
    (#"(?i)(?<=[.:!?]) +new paragraph[.,]? +"#, "\n\n"),
    (#"(?i)(?<=[.:!?]) +new line[.,]? +"#, "\n"),
    (#"^((?:Hi|Hello|Hey|Dear) \p{Lu}[\p{L}'’-]+(?: \p{Lu}[\p{L}'’-]+)?,) +"#, "$1\n\n"),
    (#"(?i)\b(I|we) (?:went|go) ahead and \1 "#, "$1 "),
    (#"(?i)\b(I['’]ve|we['’]ve) gone ahead and \1 "#, "$1 "),
    // Keep literal directions ("go ahead and I'll follow"). Only shorten
    // conditional requests before a clear action verb.
    (
      #"(?i)\b(if you (?:can|could)|(?:once|when) (?:[\p{L}'’]+ ){0,6}[\p{L}'’]+,) go ahead and (?=(?:add|check|create|draft|find|make|open|reserve|review|run|send|set|share|start|update|use|write)\b)"#,
      "$1 "
    ),
    (
      // A standalone "go ahead" can grant permission. Keep it when a new subject follows too.
      #"(?i)\b((?:can|would|could|will) you|let['’]s|please|want to|need to|have to) go ahead and "#
        + #"(?!\s*(?:I|we|you|they|he|she|it|then)\b)"#,
      "$1 "
    ),
    (#"(?i)^(very) +(very)\b"#, "$1, $2"),
    (
      #"(?i)\b(need|want|use|add|with|as to|give me) like (?!"# + estimate
        + #")(?=an? |the |why |how |what )"#, "$1 "
    ),
    (#"(?i)\b(the|a) like \1 "#, "$1 "),
    (#"(?i)\blike, you know, +"#, ""),
    (#"(?i) +and\. +and "#, " and "),
    (#"(?i), +(um+|uh+|erm+|ehm+), +"#, " "),
    (#"(?i)(?:^|(?<=[.!?] ))(?:um+|uh+|erm+|ehm+)\. +(?=\p{L})"#, ""),
    (#"(?i)(?:^|(?<=\s)|(?<=,))(?:um+|uh+|erm+|ehm+)\b(?![./@_-]\w)[, ]*"#, ""),
    (
      #"(?i)\b(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday),\s*(?:I mean|sorry|rather|no,? wait),?\s+(?=(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday)\b)"#,
      ""
    ),
    (
      #"(?i),[ \t]*(?:like(?!,[ \t]*(?:"# + estimate + "|" + likeAction
        + #"))|you know),[ \t]*(?=\S)"#, " "
    ),
    (#"(?i)^(?:so\s+basically|okay\s+so|so\s+um),?\s+"#, ""),
    // Remove only standalone filler introductions. Keep comparisons ("like I said")
    // and temporal connectives, even when they begin a sentence.
    (
      #"(?i)(^|[.!?] +)like +(?=I (?:(?:want|need) to|think (?:this|that|it) is)\b[^.!?\n]*\.)"#,
      "$1"
    ),
    (#"(?i)(^|[.!?] +)like, +(?=honestly,)"#, "$1"),
    // "Like, it's not logical" opens a thought; it compares nothing.
    (
      #"(^|[.!?] +)Like, +(?!(?i:"# + estimate + "|" + likeAction + #"))(?=\S)"#, "$1"
    ),
    (
      #"(?i)\b(and|but|so),? like, +(?!"# + estimate + "|" + likeAction + #")(?=\S)"#, "$1 "
    ),
    // "That sort of like, audio wave". Before an article it can still mean "resembling".
    (
      #"(?i)\b(sort|kind) of like, +(?!(?:an?|the|this|that)\b|"# + estimate + #")(?=\S)"#,
      "$1 of "
    ),
    // "I'm watching like something". "Looks like something" keeps its comparison.
    (
      #"(?i)\b((?:I['’]m|(?:we|you|they)['’]re|(?:he|she|it)['’]s|am|is|are|was|were|been|be) (?:just )?"#
        + #"(?:watching|doing|reading|building|getting|using|seeing|saying|writing|playing|recording|testing)) "#
        + #"like (?=some(?:thing)?\b)"#,
      "$1 "
    ),
    (#"(?i)\b(let us|let['’]s) like (?=(?:ask|check|try|make|see|find)\b)"#, "$1 "),
    (#"(?i)\b(so) like (?=(?:I|we|you|they) (?:can|could)\b)"#, "$1 "),
    (#"(?i)\b(or) like (?=(?:why|how) (?:do|did|does|can|could)\b)"#, "$1 "),
    // The abandoned phrase must restart immediately with the same word.
    (#"(?i)\b(how) to \1 (?=(?:I|we|you|they) (?:can|could|should)\b)"#, "$1 "),
    (#"(?i)\b(and|or) the (?=(?:for|with|on|in|to) the )"#, "$1 "),
    (
      #"(?i)\b((?:I['’]m|(?:we|you|they)['’]re) going to)(?: (?:go ahead and )?\1)+ "#,
      "$1 "
    ),
    (#"(?i)\b((?:I|we|you|they)['’]ve been)(?: \1)+ "#, "$1 "),
    // Keep a single subject and future construction only when both subjects match.
    (
      #"(?i)\b(what (I['’]m|we['’]re|they['’]re|you['’]re) going to do is) \2 going to (?=[a-z])"#,
      "$1 "
    ),
    // Adjacent positive auxiliaries and repeated phrasal verbs. Avoid negative
    // contractions, meaningful repetitions, and explicit pauses between clauses.
    (
      #"(?i)\b(it['’]s|I['’]m|(?:you|we|they)['’]re|(?:I|we|you|they)['’]ve|(?:I|we|you|they|he|she|it)['’](?:d|ll))(?: +\1)+\b"#,
      "$1"
    ),
    (
      #"(?i)\b(come|follow|check|pick|look|bring|send|set|reach|figure)(?: +\1)+ (?=(?:up|in|out|back|over)\b)"#,
      "$1 "
    ),
    (
      #"(?i)\b(I|we|you|he|she|it|they|the|a|and|to|for|is|are|can|will|this|my|our)(?:[, ]+\1)+\b"#,
      "$1"
    ),
    (
      #"(?i)\b((?:can|could|would|will) you|(?:I|we|they) (?:need|want|think|should|can|have|would|will)(?: to)?|I am|it is|in the|to the|for the|of the|on the|with the)(?:[, ]+\1)+\b(?!['’]t| +(?:not|never)\b)"#,
      "$1"
    ),
    (
      #"(?i)\bopen parenthes(?:is|es)[ ,]+([^()\n]{1,160}?)[ ,]+close parenthes(?:is|es)\b"#, "($1)"
    ),
    (#"(?m)(?:^|(?<=\s))i(?= |['’]|$)"#, "I"),
    (#" +([,!?;])"#, "$1"),
    (#", +([?!]|\.(?!\d))"#, "$1"),
  ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

  private static let dollars = try! NSRegularExpression(
    pattern:
      #"(?i)(?<![\w$.,/+-])(one|two|three|four|five|six|seven|eight|nine|ten|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|\d+(?:\.\d+)?) dollars?\b"#
  )
  private static let amounts = [
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
    "nine": 9, "ten": 10,
    "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80,
    "ninety": 90,
  ]
  private static let enumeration = try! NSRegularExpression(
    pattern:
      #"(?i)(^|[.:;,]\s+)(?:and (?:then )?)?(?:number )?(first|second|third|fourth|fifth|sixth|lastly|finally|one|two|three|four|five|six),\s+"#
  )
  // A pause after a conjunction can be misread as a full stop. Only join
  // specific continuations and never cross newlines, names, or quoted spans.
  private static let splitClause = try! NSRegularExpression(
    pattern: #"\.(?:"#
      + [
        #"(?<=\band\.) +(Check|Build|Fix|Send|Write|Make|Give|Start|Review|Optimize|Add|Update|Test|Run|Create|Deploy|Share|Open|Find|See|Take|Use|Verify|Please|Get|Tell|Let|Then)"#,
        #"(?<= but\.)(?<![Ww]ord but\.)(?<![Tt]erm but\.) +(If|The|At)"#,
        #"(?<= and then\.)(?<![Nn]ow and then\.) +(We['’]ll|Let['’]s|Hopefully)"#,
        #"(?<=\b[Ee]nsure that\.) +(Any|All|The)"#,
        #"(?<=\b(?:[Dd]on['’]t|[Dd]o not) stop\.) +(Until)(?= (?:we|I|you|they|it|the)\b)"#,
      ].joined(separator: "|") + #")\b"#
  )
  // A pause inside a request can read as its own question: "Could you please? Send it."
  private static let splitRequest = try! NSRegularExpression(
    pattern: #"\b((?:[Cc]an|[Cc]ould|[Ww]ould|[Ww]ill) you(?: (?:please|just|also))+)[?.] +"#
      + #"(Add|Build|Check|Clear|Create|Delete|Deploy|Find|Fix|Free|Get|Give|Make|Move|Open|Remove|"#
      + #"Review|Run|Send|Set|Share|Show|Start|Stop|Take|Tell|Test|Update|Use|Verify|Write)\b"#
  )
  // Nor does a pause or an ellipsis end a sentence after a word that can't finish
  // one. Only lowercase what can't be a name. "I'd love to." can end a sentence, so
  // "to" also needs a verb and its determiner, or an ellipsis.
  private static let verbPhrase =
    #"\p{Lu}\p{Ll}+ing (?:the|an?|my|our|your|their|this|that|some|it)\b(?! (?:other|next|same)\b)"#
  private static let trailedOff = try! NSRegularExpression(
    pattern: #"(?:\b(and|the|an?|because|or|my|our|your|their)(?:\.{1,3}|…) +"#
      + #"(?=(\p{Ll}|"# + verbPhrase
      + #"|(?:The|This|That|These|Those|It|We|They|Then|Some|More|An?)\b))"#
      + #"|\b([Tt]o)(?:(?:\.{3}|…) +(?=(\p{Ll}|"# + verbPhrase + #"))|\. +(?=("# + verbPhrase
      + #"))))"#
  )
  private static let ellipsis = try! NSRegularExpression(
    pattern: #"(?<=\p{L})(?:\.{3}|…) +(?=\p{Ll})"#)
  // The recognizer ends a sentence at a thinking pause. A statement opening with a
  // conjunction nearly always carries on the one before it.
  private static let conjunction = try! NSRegularExpression(
    pattern: #"(?<=[\p{Ll}\p{N}])(?<!\.\p{L})(?<!\betc|\bvs)\. +(And|So|But|Or|Because)\b"#
      + #"(,?)(?=([^.!?\n]*)([.!?]?))"#
  )
  // Questions, requests and "so far" start their own sentence.
  private static let newThought = try! NSRegularExpression(
    pattern: #"(?i)^ +(?:(?:then|so),? )?(?:what|how|why|where|when|who|which|do|does|did|is|are|can|could|"#
      + #"would|will|should|let['’]s|please|far|(?:I|we) (?:need|want) to)\b"#
  )
  private static let condition = try! NSRegularExpression(pattern: #"(?i)\b(?:if|unless)\b"#)

  static func joinPauses(_ text: String) -> String {
    guard text.contains(". ") || text.contains("? ") || text.contains("… ") else { return text }
    let result = NSMutableString(string: text)
    var range: NSRange { NSRange(location: 0, length: result.length) }
    for match in splitClause.matches(in: text, range: range).reversed() {
      let continuation = result.substring(with: match.range).dropFirst()
        .trimmingCharacters(in: .whitespaces).lowercased()
      result.replaceCharacters(in: match.range, with: " " + continuation)
    }
    for match in splitRequest.matches(in: result as String, range: range).reversed() {
      let verb = result.substring(with: match.range(at: 2)).lowercased()
      result.replaceCharacters(
        in: match.range, with: result.substring(with: match.range(at: 1)) + " " + verb)
    }
    for match in trailedOff.matches(in: result as String, range: range).reversed() {
      func group(_ choices: [Int]) -> NSRange {
        choices.map { match.range(at: $0) }.first { $0.location != NSNotFound }!
      }
      let following = group([2, 4, 5])
      var next = result.substring(with: following)
      if next.count > 1 { next = next.lowercased() }
      // The lookahead group follows the match; replace both together.
      result.replaceCharacters(
        in: NSUnionRange(match.range, following),
        with: result.substring(with: group([1, 3])) + " " + next)
    }
    for match in ellipsis.matches(in: result as String, range: range).reversed() {
      result.replaceCharacters(in: match.range, with: " ")
    }
    // A dictated list keeps the stop that closes each item.
    let source = result.copy() as! NSString
    guard enumeration.numberOfMatches(in: source as String, range: range) < 2 else {
      return source as String
    }
    // Forward, so a condition in an earlier, already joined clause is still seen.
    var offset = 0
    for match in conjunction.matches(in: source as String, range: range) {
      let word = source.substring(with: match.range(at: 1))
      let rest = source.substring(with: match.range(at: 3))
      let terminator = source.substring(with: match.range(at: 4))
      let head = result.substring(to: match.range.location + offset) as NSString
      let previous = head.rangeOfCharacter(
        from: CharacterSet(charactersIn: ".!?\n"), options: .backwards)
      let start = previous.location == NSNotFound ? 0 : NSMaxRange(previous)
      guard terminator != "?", !(word == "Because" && rest.contains(",")),
        newThought.firstMatch(
          in: rest, range: NSRange(location: 0, length: rest.utf16.count)) == nil,
        condition.firstMatch(
          in: head as String, range: NSRange(location: start, length: head.length - start)) == nil
      else { continue }
      let comma = ["And", "So", "But"].contains(word) ? "," : ""
      let joined = comma + " " + word.lowercased()
      let replaced = NSRange(location: match.range.location + offset, length: match.range.length)
      result.replaceCharacters(in: replaced, with: joined)
      offset += joined.utf16.count - match.range.length
    }
    return result as String
  }

  private static let incomplete = try! NSRegularExpression(
    pattern: #"(?i)\s(?:a|an|the|for|or|and|with|my|your|our|their|to|of)$"#)
  private static let request = try! NSRegularExpression(
    pattern:
      #"(?i)^(?:(?:so|if so|also|then), +)?(?:(?:can|could|would|will|should|do|did|have|are) (?:you|we|they)|"#
      + #"(?:is|does|has) (?:the|this|that|it)|do both|(?:is|are) there|"#
      + #"(?:can|could|would|will|do|did|have) I|should I(?![^,]*,)|"#
      + #"(?:would|could|will|can) it be|(?:how|where|why|when|what|who|which) "#
      + #"(?:do|does|did|is|was|were|are|can|could|should|would|will|has|have))\s+"#)
  private static let arrivalQuestion = try! NSRegularExpression(
    pattern:
      #"(?i)^have (?:the|our|your|those|these) (?:[\p{L}’-]+ ){1,3}(?:arrived|departed|landed|expired|disappeared)\b"#
  )
  private static let stops = try! NSRegularExpression(pattern: #"[.!?](?=\s|$)|\n"#)
  private static let abbreviation = try! NSRegularExpression(
    pattern: #"(?:^|\s)(?:Dr|Mr|Mrs|Ms|Prof|St|Jr|Sr|etc|vs|(?:[A-Za-z]\.)+[A-Za-z]|[A-Z])$"#)
  // A comma before a second request can leave the first statement with a
  // question mark. Split only independent clauses, retaining the connective.
  private static let followUp = try! NSRegularExpression(
    pattern: #", +((?:(?:and then|so|and) +)?((?:can|could|will|would) (?:you|we))\b|"#
      + #"(?:(?:and then|so|and) +)?(?:let['’]s|please)\b|"#
      + #"(?:so|and then) (?:I|we) (?:need|want) to\b)"#)
  private static let dependent = try! NSRegularExpression(
    pattern:
      #"(?i)^(?:given|as|for|to|once|since|before|after|because|although|while|without|until|provided|assuming|considering|based on|in case)\b|\b(?:if|unless|whether|when|whenever)\b"#
  )

  static func formatProse(_ output: String) -> String {
    paragraphs(DictationLayout.apply(naturalProse(output)))
  }

  static func naturalProse(_ text: String) -> String {
    let range = NSRange(text.startIndex..., in: text)
    guard SpeechRepairs.isProse(text),
      numbered.firstMatch(in: text, range: range) == nil,
      quotation.firstMatch(in: text, range: range) == nil,
      command.firstMatch(in: text, range: range) == nil
    else { return text }
    let repaired = SpeechRepairs.apply(text)
    guard repaired.contains(", "),
      !repaired.contains(where: { "[]()/".contains($0) })
    else { return repaired }
    let full = NSRange(repaired.startIndex..., in: repaired)
    guard followUp.firstMatch(in: repaired, range: full) != nil else { return repaired }
    let result = NSMutableString(string: repaired)
    // Work backwards so every range continues to address the original text.
    var end = repaired.endIndex
    for stop in stops.matches(in: repaired, range: full).reversed() {
      guard let terminator = Range(stop.range, in: repaired) else { continue }
      let sentence = repaired[terminator.upperBound..<end]
      separateRequest(sentence, in: repaired, result: result)
      end = terminator.upperBound
    }
    separateRequest(repaired[..<end], in: repaired, result: result)
    return result as String
  }

  private static func separateRequest(
    _ sentence: Substring, in text: String, result: NSMutableString
  ) {
    guard sentence.last == "." || sentence.last == "?",
      let match = followUp.firstMatch(
        in: text, range: NSRange(sentence.startIndex..<sentence.endIndex, in: text)),
      let marker = Range(match.range, in: text)
    else { return }
    let lead = text[sentence.startIndex..<marker.lowerBound].trimmingCharacters(in: .whitespaces)
    let scope = NSRange(lead.startIndex..., in: lead)
    let tail = text[marker.lowerBound..<sentence.endIndex]
    guard lead.split(whereSeparator: \.isWhitespace).count >= 12,
      tail.split(whereSeparator: \.isWhitespace).count >= 5,
      dependent.firstMatch(in: lead, range: scope) == nil,
      followUp.firstMatch(in: text, range: NSRange(marker.upperBound..<sentence.endIndex, in: text))
        == nil
    else { return }
    // A short phrase between two commas may address the listener. Keep it
    // attached to the following question, even without quotation marks.
    if let comma = lead.lastIndex(of: ","),
      lead[lead.index(after: comma)...].split(whereSeparator: \.isWhitespace).count <= 3
    {
      return
    }
    let asks = match.range(at: 2).location != NSNotFound
    guard asks || sentence.last != "?" else { return }
    if asks && sentence.last == "." {
      let terminal = text.index(before: sentence.endIndex)
      result.replaceCharacters(in: NSRange(terminal..<sentence.endIndex, in: text), with: "?")
    }
    let punctuation = request.firstMatch(in: lead, range: scope) == nil ? ". " : "? "
    let next = result.substring(with: match.range(at: 1))
    result.replaceCharacters(
      in: match.range, with: punctuation + next.prefix(1).uppercased() + String(next.dropFirst()))
  }

  // Group adjoining sentences when a question, request or transition starts a new thought.
  // Allow a softer break after long stretches of narrative, but keep lists together.
  private static let paragraph = try! NSRegularExpression(
    pattern: #"(?<=[.!?]) +(?=(?:(?:So|And|Also),? +)?(?:"#
      + #"((?:[Cc]an|[Cc]ould|[Ww]ould|[Ww]ill|[Ss]hould) (?:you|we|I)|[Pp]lease|"#
      + #"(?:[Ii]s|[Aa]re) there|(?:How|Why|Where|When|What) (?:can|do|should|is|will)|"#
      + #"(?:(?:Do|Did|Have|Are) (?:you|we|they)|Does (?:it|the|this|that)|"#
      + #"How|Why|Where|When|What|Who)(?=[^.!?]*\?))|"#
      + #"((?:(?:[Tt]hen|Now),? )?(?:(?:I|[Ww]e) (?:also |do )?(?:need|want|would like) "#
      + #"(?:(?:you|us|it|them|this|that|the \w+) )?to|"#
      + #"(?:so,? )?[Ww]hat (?:we(?:['’]re| are)|I(?:['’]m| am)) going to do (?:next )?is|"#
      // An explicit change of date starts a new passage with its following details.
      + #"(?:In|After|Before|During|Since) (?:\d{1,2}/\d{1,2}(?:/\d{2,4})?|"#
      + #"(?:(?:January|February|March|April|May|June|July|August|September|October|November|December) "#
      + #"(?:\d{1,2}, )?)?\d{4})(?=, [^.!?]*\.)|"#
      + #"(?:[Rr]egarding|[Aa]s for|[Mm]oving on to)(?= [^.!?]+,)|[Ll]astly(?=,)|"#
      + #"[Tt]he (?:next|second|third|last) (?:one|issue|point|item|topic|question|thing) is)|"#
      + #"Also|Next|Finally|Separately|Additionally|In addition|On another note|By the way|"#
      + #"Now(?=,)|For example(?=,)|And then if|then if)|"#
      + #"(I|We|You|My|They|This|In the|But|After|Then|It|Our|That|The)|"#
      + #"((?:[Tt]hen )?[Ll]et(?:['’]s| us)|Make sure|Do not (?:stop|send|change|remove|start|skip)))\b)"#
  )
  private static let openCondition = try! NSRegularExpression(
    pattern: #"(?:^|[.!?] +)(?:If|Unless|Provided|Once|When) [^,.!?]+\.$"#)
  private static let negativeRequest = try! NSRegularExpression(
    pattern: #"(?i)\b(?:I|we) (?:do not|don['’]t) (?:want|need) [^.!?]+\.$"#)
  private static let numbered = try! NSRegularExpression(pattern: #"(?:^|\s)[0-9]{1,3}[.)]\s"#)

  static func paragraphs(_ text: String) -> String {
    func hasWords(_ count: Int, in span: Substring) -> Bool {
      span.split(maxSplits: count - 1, whereSeparator: \.isWhitespace).count == count
    }
    let range = NSRange(text.startIndex..., in: text)
    guard hasWords(45, in: text[...]), !text.contains(where: \.isNewline),
      quotation.firstMatch(in: text, range: range) == nil,
      numbered.firstMatch(in: text, range: range) == nil,
      command.firstMatch(in: text, range: range) == nil
    else { return text }
    var start = text.startIndex
    var output = ""
    for match in paragraph.matches(in: text, range: range) {
      guard let gap = Range(match.range, in: text) else { continue }
      let body = text[start..<gap.lowerBound]
      let directionOnly = match.range(at: 4).location != NSNotFound
      if directionOnly {
        guard let stop = text[gap.upperBound...].firstIndex(where: { ".!?".contains($0) }),
          hasWords(6, in: text[gap.upperBound..<stop])
        else { continue }
      }
      let softBreak = match.range(at: 3).location != NSNotFound
      guard hasWords(softBreak ? 75 : 18, in: body) else { continue }
      if body.last == "." {
        // A dictated pause can leave the condition and its instruction in separate sentences.
        if openCondition.firstMatch(
          in: text, range: NSRange(body.startIndex..<body.endIndex, in: text)) != nil
        {
          continue
        }
        let prefix = String(body.dropLast().suffix(30))
        let range = NSRange(prefix.startIndex..., in: prefix)
        if abbreviation.firstMatch(in: prefix, range: range) != nil { continue }
      }
      let remaining = text[gap.upperBound...]
      let direct = match.range(at: 1).location != NSNotFound
      // Keep an immediate clarification with the limitation it qualifies.
      if remaining.hasPrefix("I ") || remaining.hasPrefix("We "),
        negativeRequest.firstMatch(
          in: text, range: NSRange(body.startIndex..<body.endIndex, in: text)) != nil
      {
        continue
      }
      // A run of questions reads as a unit, even when it spans several sentences.
      if direct && body.last == "?" && remaining.first(where: { ".!?".contains($0) }) == "?" {
        continue
      }
      guard hasWords(direct ? 4 : softBreak ? 14 : 8, in: remaining) else { continue }
      output += body + "\n\n"
      start = gap.upperBound
    }
    return output + text[start...]
  }
  private static func punctuate(_ text: String, _ result: NSMutableString) -> String {
    let ns = text as NSString
    var begin = 0
    var edits = [(NSRange, String)]()
    for stop in stops.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
      let end = NSMaxRange(stop.range)
      if ns.substring(with: stop.range) == "." {
        let body = ns.substring(with: NSRange(location: begin, length: stop.range.location - begin))
          .trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(body.startIndex..., in: body)
        let abbreviated = abbreviation.firstMatch(in: body, range: range) != nil
        if abbreviated && end < ns.length { continue }
        if request.firstMatch(in: body, range: range) != nil
          || arrivalQuestion.firstMatch(in: body, range: range) != nil
        {
          edits.append((stop.range, abbreviated ? ".?" : "?"))
        }
      }
      begin = end
    }
    for (range, replacement) in edits.reversed() {
      result.replaceCharacters(in: range, with: replacement)
    }
    return ns.substring(from: begin).trimmingCharacters(in: .whitespacesAndNewlines)
  }
  private static let instruction = try! NSRegularExpression(
    pattern:
      #"(?i)^(?:do (?:not|the (?:dishes|laundry|same|following|math|opposite))|have (?:Dr|Mr|Mrs|Ms|Prof|an?|some|fun|them|him|her|it|your))\b"#
  )
  private static let question = try! NSRegularExpression(
    pattern:
      #"(?i)^(?:can|could|would|will|should|do|did|are|is|does|have|has|what|when|how|where|why|which|who)\s+"#
  )
  private static let startWord = try! NSRegularExpression(
    pattern: #"(?:^|[?!]\s+|[a-z0-9]\.\s+|\n\n)([a-z]+)\b(?![.@/_-]\w)"#)
  private static let command = try! NSRegularExpression(
    pattern: #"(?m)^(?:git |sudo |curl |npm |ssh |/|\$ )"#)
  // Protect literal spans, while still cleaning the rest of a technical sentence.
  private static let quotation = try! NSRegularExpression(
    pattern: #"["“\x60][^"”\x60\n]+["”\x60]|(?<!\w)['‘][^\n]+?['’](?!\w)"#)
  private static let literal = try! NSRegularExpression(
    pattern:
      #"https?://[^\s]+|[\w.%+-]+@[\w.-]+\w|\b\w*_\w*\b|\b\w*(?:[a-z][A-Z]|[A-Z]{3}[a-z])\w*\b|\b[A-Z]{2,}\b|"#
      + quotation.pattern
  )
  private static func literals(_ s: String) -> [String] {
    let ns = s as NSString
    return literal.matches(in: s, range: NSRange(location: 0, length: ns.length)).map {
      ns.substring(with: $0.range)
    }
  }

  private static func list(_ s: String) -> String {
    let source = s as NSString
    let matches = enumeration.matches(in: s, range: NSRange(location: 0, length: source.length))
    guard matches.count >= 2 else { return s }
    let order = ["first", "second", "third", "fourth", "fifth", "sixth"]
    let cardinal = ["one", "two", "three", "four", "five", "six"]
    var items = [String]()
    let title = source.substring(to: matches[0].range.location)
    if !title.isEmpty { items.append(title + ":") }
    for (i, m) in matches.enumerated() {
      let name = source.substring(with: m.range(at: 2)).lowercased()
      let last = i == matches.count - 1
      guard
        (i < order.count && (name == order[i] || name == cardinal[i]))
          || (last && ["finally", "lastly"].contains(name))
      else { return s }
      let begin = NSMaxRange(m.range)
      let end = last ? source.length : matches[i + 1].range.location
      var line = source.substring(with: NSRange(location: begin, length: end - begin))
      guard !line.isEmpty else { return s }
      if !last && source.substring(from: end).hasPrefix(".") { line += "." }
      items.append("\(i+1). " + line.prefix(1).uppercased() + line.dropFirst())
    }
    return items.joined(separator: "\n")
  }

  static func basic(_ text: String) -> String {
    let marker = "\u{E000}"
    let range = NSRange(text.startIndex..., in: text)
    guard command.firstMatch(in: text, range: range) == nil, !text.contains(marker),
      !ambiguousQuantity(text)
    else {
      return text
    }
    // Reuse one pass over literal spans for masking and restoration.
    let spans = literal.matches(in: text, range: range)
    guard !spans.isEmpty else { return format(text, preserveBoundary: false) }
    let source = text as NSString
    var cursor = 0
    var masked = ""
    for span in spans {
      masked += source.substring(
        with: NSRange(location: cursor, length: span.range.location - cursor))
      masked += marker
      cursor = NSMaxRange(span.range)
    }
    masked += source.substring(from: cursor)
    if !masked.contains(where: \.isWhitespace) { return text }
    let result = format(masked, preserveBoundary: true)
    let protected = spans.map { source.substring(with: $0.range) }
    let pieces = result.components(separatedBy: marker)
    guard pieces.count == protected.count + 1 else { return text }
    return zip(pieces, protected).map { $0 + $1 }.joined() + (pieces.last ?? "")
  }

  // Keep ranges in UTF-16 while a sequence of ICU rules edits the same text.
  static func apply(_ edits: [(NSRegularExpression, String)], to text: NSMutableString) {
    for (rule, replacement) in edits {
      _ = rule.replaceMatches(
        in: text, range: NSRange(location: 0, length: text.length), withTemplate: replacement)
    }
  }

  private static func format(_ text: String, preserveBoundary: Bool) -> String {
    let formatted = NSMutableString(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
    apply(edits, to: formatted)
    var s = formatted.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty else { return text }
    s = joinPauses(s)
    let ms = NSMutableString(string: s)
    for m in dollars.matches(in: s, range: NSRange(location: 0, length: ms.length)).reversed() {
      let amount = ms.substring(with: m.range(at: 1))
      let before = ms.substring(to: m.range.location)
      if let prev = before.lowercased().split(whereSeparator: \.isWhitespace).last,
        amounts[String(prev)] != nil
          || ["hundred", "thousand", "million", "billion", "and", "negative", "minus", "point"]
            .contains(prev)
          || prev.last == "-"
      {
        continue
      }
      ms.replaceCharacters(
        in: m.range, with: "$" + (amounts[amount.lowercased()].map(String.init) ?? amount))
    }
    s = ms as String
    guard s.contains(where: \.isWhitespace) else { return s }
    if preserveBoundary && s == text { return list(s) }
    for m in startWord.matches(in: s, range: NSRange(location: 0, length: ms.length)).reversed() {
      let r = NSRange(location: m.range(at: 1).location, length: 1)
      ms.replaceCharacters(in: r, with: ms.substring(with: r).uppercased())
    }
    s = ms as String
    let sentence = punctuate(s, ms)
    s = ms as String
    if s.split(whereSeparator: \.isWhitespace).count >= 3,
      incomplete.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) == nil,
      s.last?.isLetter == true || s.last?.isNumber == true
    {
      let range = NSRange(sentence.startIndex..., in: sentence)
      let asks =
        question.firstMatch(in: sentence, range: range) != nil
        && instruction.firstMatch(in: sentence, range: range) == nil
      s += asks ? "?" : "."
    }
    return list(s)
  }

  private static let anchors = try! NSRegularExpression(
    pattern: #"(?i)\blike(?=(?:,[ \t]*|[ \t]+)"# + estimate + #"|,[ \t]*"# + likeAction + ")|"
      + #"!=|[<>=≤≥≠]+|[+$€£−-]?(?:\.\d+|\d+(?:[.,:/]\d+)*)%?(?:mcg|mmol|mg|ml|kg|cm|mm|g|l)?|\b(?:zero|"#
      + numberWords
      + #"|hundred|thousand|million|billion|no|not|never|without|none|negative|whose|only|except|neither|nor|unless|positive|denies|denied|may|might|possibly|uncertain|mg|mcg|ml|kg|mm|cm|mmol|units|twice|daily|weekly|once|percent)\b|\b\w+_\w+\b"#
  )
  // Raw speech often lacks the apostrophe; adding it mustn't look like a new negation.
  private static let bareNegation =
    #"\b(do|does|did|is|are|was|were|has|have|had|could|would|should|ca|wo)nt\b"#
  private static func normalized(_ s: String) -> String {
    s.lowercased().replacingOccurrences(of: "can't", with: "cant")
      .replacingOccurrences(of: "can’t", with: "cant")
      .replacingOccurrences(of: "won't", with: "wont")
      .replacingOccurrences(of: "won’t", with: "wont")
      .replacingOccurrences(of: #"\bcant\b"#, with: "ca not", options: .regularExpression)
      .replacingOccurrences(of: bareNegation, with: "$1 not", options: .regularExpression)
      .replacingOccurrences(of: "n’t", with: " not").replacingOccurrences(
      of: "n't", with: " not"
    )
    .replacingOccurrences(of: "cannot", with: "can not")
  }
  private static func facts(_ s: String) -> [String] {
    let ns = s as NSString
    return anchors.matches(in: s, range: NSRange(location: 0, length: ns.length)).map {
      ns.substring(with: $0.range)
    }
  }
  // A word set cannot distinguish swapping two destinations, or removing
  // the second condition from a pair of requests. Keep every occurrence
  // of a condition and check the order of words whose counts are unchanged.
  private static let conditions: Set<Substring> = [
    "if", "unless", "until", "before", "after", "whether", "while", "except",
    "can", "could", "would", "should", "must", "shall", "will", "perhaps", "probably",
  ]
  private static func keepsOrder(_ input: String, _ output: String) -> Bool {
    if input == output { return true }
    let before = input.split { !$0.isLetter && !$0.isNumber }
    let after = output.split { !$0.isLetter && !$0.isNumber }
    if before == after { return true }
    func qualifications(_ words: [Substring]) -> [Substring] {
      var result = [Substring]()
      for (i, word) in words.enumerated() where conditions.contains(word) {
        // Allow a stutter ("can can") or an immediately repeated lead-in
        // ("could we could we"). Never skip an intervening action.
        if i > 0, words[i - 1] == word { continue }
        if i >= 2, i + 1 < words.count, words[i - 2] == word,
          words[i - 1] == words[i + 1],
          ["i", "you", "he", "she", "it", "we", "they"].contains(words[i - 1])
        {
          continue
        }
        result.append(word)
      }
      return result
    }
    guard qualifications(before) == qualifications(after) else { return false }
    var delta = [Substring: Int]()
    for word in before { delta[word, default: 0] += 1 }
    for word in after { delta[word, default: 0] -= 1 }
    return before.lazy.filter { delta[$0] == 0 }
      .elementsEqual(after.lazy.filter { delta[$0] == 0 })
  }

  // Moving a full stop can turn "if … we must …" into an unconditional
  // instruction even when every word survives in exactly the same order.
  // Compare the words across each break. Keep existing breaks as well.
  // Ignore periods inside quantities and common titles or abbreviations
  // while finding a clause boundary. The fact checks still use the full text.
  private static let internalStops = try! NSRegularExpression(
    pattern: #"\.(?=\d)|\b(?:(?:dr|mr|mrs|ms|prof|st|jr|sr|etc|vs)\.|(?:[a-z]\.){2,})(?=\s+\p{L})"#)
  private static let boundary =
    #"\b([\p{L}\p{N}]+)[.!?;\r\n\u2028\u2029]+\s*(?=([\p{L}\p{N}]+)\b)"#
  private static let sentenceBreak = try! NSRegularExpression(pattern: boundary)
  private static let conditionalBreak = try! NSRegularExpression(
    pattern: #"\b(?:if|unless)\b[^,;:.!?\r\n\u2028\u2029]{1,240}?"# + boundary)

  private static func keepsConditionalBreaks(_ input: String, _ output: String) -> Bool {
    if input == output || (!input.contains("if") && !input.contains("unless")) { return true }
    func masked(_ text: String) -> String {
      internalStops.stringByReplacingMatches(
        in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
    }
    let input = masked(input)
    let output = masked(output)
    func breaks(_ text: String, _ pattern: NSRegularExpression) -> [String] {
      let ns = text as NSString
      return pattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
        .map { ns.substring(with: $0.range(at: 1)) + " " + ns.substring(with: $0.range(at: 2)) }
    }
    let before = breaks(input, conditionalBreak)
    let after = breaks(output, conditionalBreak)
    if before == after { return true }
    // Adding a comma can close a condition without moving a sentence break.
    let relevant = Set(before + after)
    return breaks(input, sentenceBreak).filter(relevant.contains)
      == breaks(output, sentenceBreak).filter(relevant.contains)
  }

  // Doubled words that change the meaning when one is dropped.
  private static let intentionalRepeat = try! NSRegularExpression(
    pattern: #"(?i)\b(very|no|had|that|her),? +\1\b"#)

  static func safe(_ candidate: String, for input: String) -> Bool {
    func repeats(_ text: String) -> Int {
      intentionalRepeat.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }
    guard repeats(candidate) >= repeats(input) else { return false }
    if preserves(candidate, input) { return true }
    // Dropping a stutter or an explicit self-correction removes words, names and
    // "no" from the original. Judge such an edit against the repaired wording.
    let repaired = SpeechRepairs.collapseStutters(basic(input), includingDoubles: true)
    if repaired != input && preserves(candidate, repaired) { return true }
    // A misheard word or a spoken correction. Apply only the bounded ones to the
    // input, then hold the edit to the same checks.
    let heard = WordRepairs.apply(candidate, to: input)
    guard heard != input else { return false }
    return preserves(candidate, heard)
      || preserves(candidate, SpeechRepairs.collapseStutters(basic(heard), includingDoubles: true))
  }

  private static func preserves(_ candidate: String, _ input: String) -> Bool {
    guard !candidate.isEmpty, candidate.count <= input.count * 2 + 10,
      candidate == input || !ambiguousQuantity(input),
      literals(input) == literals(candidate)
    else { return false }
    let nameSource = input.replacingOccurrences(of: "n’t", with: " not")
      .replacingOccurrences(of: "n't", with: " not")
    let names = Set(
      nameSource.split { !$0.isLetter }.filter {
        $0.count > 1 && $0.first?.isUppercase == true
      }.map { $0.lowercased() }
    ).subtracting([
      "um", "uh", "okay", "so", "then", "and", "like", "but", "well", "yeah", "erm", "basically",
    ])
    func order(_ text: String) -> [String] {
      text.lowercased().split { !$0.isLetter }.map(String.init).filter(names.contains)
    }
    let before = normalized(input)
    let after = normalized(candidate)
    // Another "like" elsewhere mustn't hide the loss of a meaningful one. Only the
    // ones the rules also treat as filler may go.
    func likes(_ text: String) -> Int {
      text.split { !$0.isLetter }.lazy.filter { $0 == "like" }.count
    }
    let kept = likes(after)
    if kept < likes(before), kept < likes(normalized(basic(input))) { return false }
    guard order(before) == order(after), facts(before) == facts(after),
      keepsOrder(before, after), keepsConditionalBreaks(before, after)
    else { return false }
    // Equal negation counts can still reverse which action is prohibited.
    // Look past verbs and articles ("not send the …") to protect the actual object.
    func qualifiedPhrases(_ text: String) -> [[Substring]] {
      let words = text.split { !$0.isLetter && !$0.isNumber }
        .filter { !["um", "uh", "erm"].contains($0) }
      return words.indices.compactMap { i in
        guard
          ["no", "not", "never", "without", "unless", "denies", "denied", "except", "only"]
            .contains(words[i])
        else { return nil }
        return Array(words[(i + 1)...].prefix(4))
      }
    }
    guard qualifiedPhrases(before) == qualifiedPhrases(after) else { return false }
    let words = tokens(before)
    let result = tokens(after)
    let additions = result.subtracting(words).subtracting([
      "not", "do", "does", "did", "is", "are", "will", "can", "could", "should", "would",
    ])
    guard additions.count <= words.count / 12 else { return false }
    // An overlap percentage can hide a missing destination or qualification. Accept
    // dropped words only when the existing rules also recognize them as expendable.
    let missing = words.subtracting(result)
    if missing.isEmpty { return true }
    let required = normalized(basic(input)).replacingOccurrences(
      of: #"^(?:so|well|okay|basically), +"#, with: "", options: .regularExpression)
    return missing.isDisjoint(with: tokens(required))
  }

  // The commas a chat message usually skips.
  private static let lightCommas: [(NSRegularExpression, String)] = [
    (#"(?<=\p{L}), +(?=(?:but|so) )"#, " "),
    (#"(?m)(^|[.?!] +)(So|Now|Also), +"#, "$1$2 "),
  ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

  // After a pause, require a noun continuation. "Mac, book the room"
  // and "Turn on the Mac. Book it today." are separate instructions.
  private static let splitMacBook = try! NSRegularExpression(
    pattern: #"(?i)(?<![\w./@+-])mac(?:\h+|"#
      + #"(?:,|\.{1,3}|…|[–—])\h+(?=books?(?:$|[,;:!?‘’']|\.(?!\w)|"#
      + #"\h+(?:pro|air|is|are|was|were|has|have|had|can|will|won['’]t|does|doesn['’]t|at|on|in|for|with|to|and|but|or|from|yesterday|today)\b))"#
      + #"|\?\h+(?=book\h+(?:pro|air)\b))book(?=s?(?![\w]|[./@+-]\w))"#)

  // Leave the ordinary noun “railway” alone unless the recognizer split it.
  private static let splitProducts = try! NSRegularExpression(
    pattern: #"(?i)(?<![\w./@+-])(?:cloud\h*fl(?:are|air)|rail\h+way|git\h+(?:hub|lab)|tail\h+scale|chat\h+gpt|open\h+ai)(?!\w|[./@+-]\w)"#)
  private static let productNames = Dictionary(
    uniqueKeysWithValues: (DeveloperVocabulary.common + ["Railway"]).map { ($0.lowercased(), $0) })

  // Apply casing last: cleanup, safety checks and abbreviation detection need the
  // original case. Snippets and literals skip punctuation edits but not casing.
  static func styled(
    _ text: String, style: Style, preservePunctuation: Bool = false, terms: [Term] = []
  ) -> String {
    guard style != .verbatim else { return text }
    var output = text
    if !preservePunctuation, text.range(of: "mac", options: .caseInsensitive) != nil {
      let range = NSRange(text.startIndex..., in: text)
      if command.firstMatch(in: text, range: range) == nil,
        quotation.firstMatch(in: text, range: range) == nil,
        splitMacBook.firstMatch(in: text, range: range) != nil
      {
        // Respect scoped dictionary spellings, including an intentional
        // two-word spelling produced by an earlier inline substitution.
        let enabled = terms.lazy.filter { $0.applies(to: style) }
        let spelling = enabled.compactMap(\.spelling).first {
          $0.caseInsensitiveCompare("mac book") == .orderedSame
            || $0.caseInsensitiveCompare("macbook") == .orderedSame
        } ?? enabled.first {
          $0.phrase.caseInsensitiveCompare("mac book") == .orderedSame && $0.spelling != nil
        }?.spelling ?? "MacBook"
        output = splitMacBook.stringByReplacingMatches(
          in: text, range: range, withTemplate: NSRegularExpression.escapedTemplate(for: spelling))
      }
    }
    if !preservePunctuation, style != .medical {
      let range = NSRange(output.startIndex..., in: output)
      let matches = splitProducts.matches(in: output, range: range)
      if !matches.isEmpty, command.firstMatch(in: output, range: range) == nil,
        quotation.firstMatch(in: output, range: range) == nil
      {
        let repaired = NSMutableString(string: output)
        for match in matches.reversed() {
          let original = repaired.substring(with: match.range)
          let key = original.filter { !$0.isWhitespace }.lowercased()
          guard let name = productNames[key == "cloudflair" ? "cloudflare" : key] else { continue }
          let custom = terms.lazy.filter { $0.applies(to: style) }.compactMap(\.spelling).first {
            $0.caseInsensitiveCompare(name) == .orderedSame ||
              $0.caseInsensitiveCompare(original) == .orderedSame
          }
          repaired.replaceCharacters(in: match.range, with: custom ?? name)
        }
        output = repaired as String
      }
    }
    guard style == .veryCasual else { return output }
    return (preservePunctuation ? output : chatPunctuation(output)).lowercased()
  }

  private static func chatPunctuation(_ text: String) -> String {
    let range = NSRange(text.startIndex..., in: text)
    guard command.firstMatch(in: text, range: range) == nil else { return text }
    let result = NSMutableString(string: text)
    if quotation.firstMatch(in: text, range: range) == nil { apply(lightCommas, to: result) }
    if result.hasSuffix("."), !result.hasSuffix("..") {
      let stop = result.length - 1
      if abbreviation.firstMatch(in: result as String, range: NSRange(location: 0, length: stop)) == nil {
        result.deleteCharacters(in: NSRange(location: stop, length: 1))
      }
    }
    return result as String
  }
}
struct Wire: Codable {
  enum Action: String, Codable { case begin, insert, sync, ping, prepareCleanup, cleanup }
  var action: Action
  var id = UUID()
  var text: String?
  var notes: [Note]?
  var baseline: [UUID: UUID]?
  var style: Style?
}
struct Reply: Codable {
  var ok: Bool
  var message: String
  var notes: [Note]?
  var id: UUID?
  var cleaned: String?
}
