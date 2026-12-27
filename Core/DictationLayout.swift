import Foundation

/// Layout for longer English dictations. Never infer a task from a noun or
/// change the scope of a request by separating it from its prerequisites.
enum DictationLayout {
  private static let actions = Set(
    """
    add archive attach book bring build call change check close collect compare complete
    confirm copy create delete deploy download draft edit export file find finish fix get
    give include inform install invite keep leave make move open organize paste pick prepare print
    pull push read record remove resume review run save schedule select send set share start submit
    take sync test turn update use verify write
    """.split(whereSeparator: \.isWhitespace))

  // Unambiguous continuations and a few common action/result comma splices.
  // Require a new sentence before the subject to avoid splitting "if I click …".
  private static let repairs: [(NSRegularExpression, String)] = [
    // Set off an interruption with a second comma only when it already
    // has a closing comma and a main clause follows.
    (
      #"\b(why) (even (?:though|if) (?:I|we|you|he|she|it|they|the) [^,.!?]{2,100}, )(?=(?:I|we|you|he|she|it|they|the|there)\b)"#,
      "$1, $2"
    ),
    (#"\b(not sure) as to why, even (though|if) "#, "$1 why, even $2 "),
    // A named control in a direct question. Keep the label's case intact.
    (
      #"(^|[.!?] +)((?:(?:And|So) )?(?:[Ww]hat|[Ww]here) is )(?!(?:The|My|Your|Our|This|That|A|An) )((?:[A-Z][a-z]+ ){2,3}(?:step|menu|button|tab|feature|panel|option|setting))\?"#,
      "$1$2the $3?"
    ),
    (
      #"(^|[.!?] +)It['’]s (I (?:want|need|plan) to )(?=[a-z])(?!(?:[^.!?,]*\bor\b))(?=[^.!?,]+\.)"#,
      "$1$2"
    ),
    (#"(^|[.!?] +)I['’]m\. Feel like I(?=['’]m | should | can | could )"#, "$1I feel like I"),
    (
      #"(^|\. +)((?:I|We) would)\. Love to (?=(?:see|hear|meet|join|help|visit|work|read|try|go|come) )"#,
      "$1$2 love to "
    ),
    (#"(\bwhether [^.!?\n]{1,220})\. Or not(?=,|\.)"#, "$1 or not"),
    (
      #"(\b(?:[Ll]et me know|[Ll]et us know|[Ss]end it|[Cc]heck it) and then)\. We(['’]ll )"#,
      "$1 we$2"
    ),
    (#"(\b(?:talking|thinking|asking) about) How (?=(?:we|I|you|they) )"#, "$1 how "),
    (#"(\b(?:is|was|are|were) (?:not )?being) Correctly (?=[a-z])"#, "$1 correctly "),
    (
      #"(^|[.!?] +)(I (?:(?:sign(?:ed)?|log(?:ged)?) (?:in|out)|(?:click|clicked|tap|tapped|press|pressed) (?:on )?(?:the|that|this) (?:(?!when |if |while )[a-z]+ ){0,2}[a-z]+)), it (?=(?:just|then|automatically|successfully|immediately|didn['’]t|doesn['’]t|opens?|shows?|takes?|loads?) )"#,
      "$1$2. It "
    ),
  ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

  static func apply(_ text: String) -> String {
    if text.contains(where: \.isNewline) { return repairList(text) }
    guard SpeechRepairs.isProse(text) else { return text }
    let repaired = repairClauses(text)
    guard !repaired.contains(where: { "/@()[]".contains($0) }) else { return repaired }
    let corrected = correctDescription(repaired)
    if let ordered = orderedSteps(corrected) { return ordered }
    return splitDirections(parallelRequests(corrected))
  }

  private static func repairClauses(_ text: String) -> String {
    let result = NSMutableString(string: rejoinPhrase(text))
    Clean.apply(repairs, to: result)
    return result as String
  }

  // Capture the first word after a premature stop. Keep names, commands
  // and complete thoughts such as "That is what it looks like. The ..." intact.
  private static let interrupted = try! NSRegularExpression(
    pattern:
      #"(?:\b(?:[Mm]ak(?:e|ing)|[Dd]o(?:ing)?|[Nn]eed|[Rr]equire) (?:minor|major|temporary|superficial|important|necessary|significant|small|additional|permanent|substantial|urgent)\. "#
      + #"(?=(?:Changes|Repairs|Fixes|Updates|Improvements|Adjustments|Modifications|Corrections|Revisions|Edits)\.(?: |$))"#
      + #"|(?:^|[.!?] +)It (?:seems|looks|sounds) like\. (?=(?:The|This|That|We|You|They|He|She|It) [a-z]))([A-Z][a-z]+)"#
  )
  private static func rejoinPhrase(_ text: String) -> String {
    guard text.contains(". ") else { return text }
    let matches = interrupted.matches(in: text, range: NSRange(text.startIndex..., in: text))
    guard !matches.isEmpty else { return text }
    let result = NSMutableString(string: text)
    for match in matches.reversed() {
      let word = match.range(at: 1)
      let span = NSRange(location: word.location - 2, length: word.length + 2)
      result.replaceCharacters(in: span, with: " " + result.substring(with: word).lowercased())
    }
    return result as String
  }

  // Only resolve an explicit reversal with the identical plural noun and
  // adjective on both sides. Limit this to nonclinical descriptions.
  private static let reversal = try! NSRegularExpression(
    pattern:
      #"\b((?:to|for|in|from|with|getting|finding|looking at) )"#
      + #"(registered|local|public domain|open access|public|private|published|available|online|active|archived) "#
      + #"(documents|journals|articles|papers|books|works|files|issues|reports|projects|members|users), or sorry, "#
      + #"(\3 (?:that|who|which) (?:are not|aren['’]t) \2)(?=, then |[.!?]|$)"#
  )
  private static let ambiguous = try! NSRegularExpression(
    pattern:
      #"(?i)\d|\b(?:only|both|and|neither|either|no|not|never|without|unless|except|if|maybe|perhaps|might|may|could|should|must|one|two|three|four|five|some|all)\b|n['’]t\b"#
  )
  private static func correctDescription(_ text: String) -> String {
    guard text.contains(", or sorry, "),
      let match = reversal.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
      let span = Range(match.range, in: text)
    else { return text }
    let lead = String(text[..<span.lowerBound].reversed().prefix { !".!?".contains($0) }.reversed())
    guard ambiguous.firstMatch(in: lead, range: NSRange(lead.startIndex..., in: lead)) == nil
    else { return text }
    let replacement = reversal.replacementString(for: match, in: text, offset: 0, template: "$1$4")
    return text.replacingCharacters(in: span, with: replacement)
  }

  // Only convert a complete, contiguous sequence of explicit imperative steps.
  // "First class …" or a follow-up question is ordinary prose.
  private static func orderedSteps(_ text: String) -> String? {
    guard text.hasPrefix("First ") || text.contains(": First ") else { return nil }
    let parts = text.components(separatedBy: ": ")
    guard parts.count <= 2, let body = parts.last, body.hasSuffix(".") else { return nil }
    let items = body.dropLast().components(separatedBy: ". ")
    let ordinal = ["First", "Second", "Third", "Fourth", "Fifth", "Sixth"]
    guard (3...ordinal.count).contains(items.count) else { return nil }
    var lines = parts.count == 2 ? [parts[0] + ":"] : []
    for (index, item) in items.enumerated() {
      let words = item.split(separator: " ", maxSplits: 2)
      let last = index == items.count - 1 && (words.first == "Finally" || words.first == "Lastly")
      guard words.count == 3, words[0] == ordinal[index] || last, actions.contains(words[1]),
        !item.contains(where: { ".!?".contains($0) })
      else { return nil }
      let instruction = item.dropFirst(words[0].count + 1)
      lines.append(
        "\(index + 1). " + instruction.prefix(1).uppercased() + instruction.dropFirst() + ".")
    }
    return lines.joined(separator: "\n")
  }

  // A new topic after the last numbered goal needs a way out of the list.
  private static let transition = try! NSRegularExpression(
    pattern:
      #"(?<=[.!?]) (?=(?:So,? what we['’]re going to do|Now,? let['’]s|On another note,|Separately,|Moving on,|That covers the)\b)"#
  )

  private static func repairList(_ text: String) -> String {
    guard !text.contains("\n\n") else { return text }
    var lines = text.components(separatedBy: "\n")
    guard (4...7).contains(lines.count), lines[0].last == ":",
      lines.indices.dropFirst().allSatisfy({ lines[$0].hasPrefix("\($0). ") }),
      lines.allSatisfy(SpeechRepairs.isProse)
    else { return text }
    // Input with existing line breaks bypasses this pass in OpenWhispr.finish.
    // Never join a fragment to the previous numbered item.
    for index in lines.indices.dropFirst() {
      lines[index] = repairClauses(lines[index])
    }
    let last = lines[lines.count - 1]
    guard let match = transition.firstMatch(in: last, range: NSRange(last.startIndex..., in: last)),
      let gap = Range(match.range, in: last),
      last[gap.upperBound...].split(whereSeparator: \.isWhitespace).count >= 12
    else { return lines.joined(separator: "\n") }
    lines[lines.count - 1] = last.replacingCharacters(in: gap, with: "\n\n")
    return lines.joined(separator: "\n")
  }

  private static let opening = try! NSRegularExpression(
    pattern:
      #"^(?:(?:Okay|Yeah|Yes), )?(?:(?:[Pp]lease|[Gg]o ahead and) )?([A-Za-z]+) "#)
  private static let condition = try! NSRegularExpression(
    pattern:
      #"(?i)\b(?:if|unless|when|while|provided|only|after|until|before|without|except|not|never|whether|instead|or|might|(?<!in )may|should|could|would|no)\b|n['’]t\b"#
  )

  // A qualifier anywhere can apply to every item. Allow explicit sequencing
  // ("when that's done") that refers back to a previous instruction.
  private static let sharedCondition = try! NSRegularExpression(
    pattern:
      #"(?i)\b(?:unless|if(?! that['’]s possible$)|provided|only|except|as long as|or|until|before|after|"#
      + #"once|while|without|assuming|pending|as soon as|in case|whenever|"#
      + #"when(?! (?:all (?:of )?)?(?:that|this|it)(?:['’]s| is) (?:done|finished|complete)\b))\b"#
  )
  private static func hasSharedCondition(_ text: String) -> Bool {
    sharedCondition.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }

  // Match a transitive instruction with an explicit object. A bare action
  // word could just as easily be a noun in a list of things to review.
  private static let directedAction = try! NSRegularExpression(
    pattern: #"^([a-z]+) (?:the|an?|my|our|your|this|that|these|those|(?:Mr|Mrs|Ms|Dr|Prof)\.) \S+"#
  )
  private static let sentenceStop = try! NSRegularExpression(
    pattern: #"(?<!Dr)(?<!Mr)(?<!Ms)(?<!Mrs)(?<!Prof)\.(?= |$)"#)
  private static let subordinate = try! NSRegularExpression(
    pattern:
      #"(?i)\b(?:said|says?|asked(?= )|told|wrote|according|because|so that|who|which|whether)\b"#)

  private static func parallelRequests(_ text: String) -> String {
    let openings = ["Let's ", "Let’s ", "Let us ", "Please "]
    guard let intro = openings.first(where: text.hasPrefix),
      text.contains(", and ") || text.contains(". And ")
    else { return text }
    func independent(_ part: String) -> Bool {
      let range = NSRange(part.startIndex..., in: part)
      return !hasSharedCondition(part)
        && condition.firstMatch(in: part, range: range) == nil
        && subordinate.firstMatch(in: part, range: range) == nil
    }
    func action(_ part: String) -> Substring? {
      guard
        let match = directedAction.firstMatch(
          in: part, range: NSRange(part.startIndex..., in: part)),
        let verb = Range(match.range(at: 1), in: part), actions.contains(part[verb])
      else { return nil }
      return part[verb]
    }

    // Keep the speaker's shared "let's" or "please" over all three actions.
    // Restrict the edit to the opening sentence, allowing titles before names.
    var body = String(text.dropFirst(intro.count))
    if let match = sentenceStop.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
      let stop = Range(match.range, in: body)
    {
      let sentence = String(body[..<stop.lowerBound])
      let tasks = sentence.components(separatedBy: " and ")
      if tasks.count == 3, tasks[1].hasSuffix(","),
        sentence.filter({ $0 == "," }).count == 1,
        !sentence.contains(where: { "?!:;".contains($0) }),
        !sentence.contains(" to "), !sentence.contains(" that "),
        independent(sentence), Set(tasks.compactMap(action)).count == 3
      {
        body = tasks[0] + ", " + tasks[1] + " and " + tasks[2] + body[stop.lowerBound...]
      }
    }

    // Drop repeated sentence-opening conjunctions only for a complete
    // run of directions. Keep single continuations and qualifications.
    let parts = body.components(separatedBy: ". And ")
    guard (3...6).contains(parts.count), text.hasSuffix("."),
      !text.contains(where: { "?!:;".contains($0) }),
      let first = body.split(separator: " ", maxSplits: 1).first, actions.contains(first),
      independent(body)
    else { return intro + body }
    let lead = parts[0]
    for match in sentenceStop.matches(in: lead, range: NSRange(lead.startIndex..., in: lead)) {
      guard let stop = Range(match.range, in: lead),
        openings.contains(where: lead[stop.upperBound...].dropFirst().hasPrefix)
      else { return intro + body }
    }
    var result = intro + lead
    for part in parts.dropFirst() {
      guard action(part) != nil, !part.contains(". ") else { return intro + body }
      result += ". " + part.prefix(1).uppercased() + part.dropFirst()
    }
    return result
  }

  private static func splitDirections(_ text: String) -> String {
    guard text.hasSuffix("."), !text.dropLast().contains(where: { ".?!:;".contains($0) }),
      let match = opening.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
      let action = Range(match.range(at: 1), in: text),
      actions.contains(Substring(text[action].lowercased()))
    else { return text }
    let parts = text.components(separatedBy: ", and ")
    guard (3...6).contains(parts.count), parts[0].split(separator: " ").count >= 9 else {
      return text
    }
    guard !parts.contains(where: hasSharedCondition)
    else { return text }
    var result = parts[0]
    for index in parts.indices.dropFirst() {
      let part = parts[index]
      let words = part.split(separator: " ")
      let task = words.dropFirst(words.first == "then" ? 1 : 0)
      guard let verb = task.first, actions.contains(verb) else { return text }
      let last = index == parts.count - 1
      if last && task.count < 4 {
        result += ", and " + part
        continue
      }
      // A local courtesy phrase can stay with its own action. A condition in
      // any other preceding clause might apply to all remaining instructions.
      let previous = parts[index - 1]
      let phrase =
        index > 1 && previous.hasSuffix(" if that's possible")
        ? String(previous.dropLast(" if that's possible".count)) : previous
      guard task.count >= 4,
        condition.firstMatch(in: phrase, range: NSRange(phrase.startIndex..., in: phrase)) == nil
      else { return text }
      result += ". " + part.prefix(1).uppercased() + part.dropFirst()
    }
    return result
  }
}
