import Foundation

/// Extra local repairs for conversational prose after the basic cleanup pass.
enum SpeechRepairs {
  // Quoted speech can include the very disfluencies we're looking for. A leading
  // apostrophe could be a single quote, but an apostrophe in a contraction is fine.
  private static let literal = try! NSRegularExpression(
    pattern: #"["“”«»‘\x60{}<>_=|\\]|(?<!\w)['’]|(?:^| )--\w"#
      + #"|^ *(?:git|sudo|curl|npm|ssh|echo|printf|python3?|swift|sh|bash) |^ *[/~$]"#)

  private static let edits: [(NSRegularExpression, String)] = [
    // Keep a pause or repetition for emphasis unless it restarts an
    // unfinished construction with the same subject and auxiliary.
    (
      #"(^|[.!?] +)(I was|We were|You were|They were|He was|She was)"#
        + #"(?:,? (?i:\2))+ (?=(?:hoping|trying|planning|going|about) to \p{Ll})"#, "$1$2 "
    ),
    // Only collapse exact repetitions of unfinished grammatical phrases.
    (
      #"(?<!\S)((?:[Ww]hat|[Hh]ow|[Ww]here|[Ww]hen|[Ww]hy) (?:I|we|you|they|she|he) (?:can|could|should|would|will)"#
        + #"|(?:I was|[Ww]e were|[Tt]hey were|[Yy]ou were|I['’]m|(?:[Ww]e|[Tt]hey|[Yy]ou)['’]re) (?:going|trying|planning) to"#
        + #"|(?:[Ii]f )?(?:(?:I|[Ww]e|[Yy]ou|[Tt]hey) (?:need|want|plan)"#
        + #"|(?:[Hh]e|[Ss]he|[Ii]t) (?:needs|wants|plans)) "#
        + #"(?:the|an|to(?: (?:get|check|find|make|send|take|use|see|start|finish|review) (?:the|an?))?)"#
        + #"|(?:about|from|into|through|with|on|in|for|to) (?:the|our|your|their|my))"#
        + #"(?:,? (?:like, )?(?![A-Z]{2})(?i:\1))+ "#,
      "$1 "
    ),
    // Keep the speaker's modifier and the completed verb.
    (
      #"(?<!\S)((?:I|[Ww]e|[Yy]ou|[Tt]hey|[Hh]e|[Ss]he) )(needs?|wants?|plans?) ((?:still|also|really|actually) \2 to )"#,
      "$1$3"
    ),
    // Keep both actions and their conjunction. Avoid "a" which can name a key.
    (#"(?<!\S)([a-z]+ing) (the|an) ((?:or|and) [a-z]+ing \2 )"#, "$1 $3"),
    // Both occurrences in "gave her her coat" can be meaningful.
    (#"(?<!\S)([Hh]er her)(?: her)+ "#, "$1 "),
    // "Its" can't stand alone as an indirect object. Limit this to verbs
    // taking a noun so a missing apostrophe in "think its their ..." is safe.
    (
      #"(?<!\S)(to (?:bring|enter|input|provide|send|share|submit|supply|use) )its "#
        + #"(?=(?:my|our|your|their) [a-z]{2,}(?: |[,.!?](?: |$)))"#,
      "$1"
    ),

    // Limit filler removal to specific contexts. "Like" can also signal a
    // comparison, a preference or an approximate quantity.
    // Require a bare verb with an object. "Like the page", "like to
    // read" and "like working" can all express the speaker's intent.
    (
      #"(?<!\S)((?:[Hh]ow|[Ww]here|[Ww]hen|[Ww]hy) (?:do|did|can|could|should) (?:I|you|we|they)"#
        + #"|(?:I|[Ww]e|[Yy]ou|[Tt]hey) (?:(?:need|want|have|plan) to|can|could|should|might)) like "#
        + #"(?=(?:check|find|identify|move|review|update|fix|use|add|send|open|read|make|write|see|compare|test"#
        + #"|(?<= to like )change(?= the (?!way|most|least|first|last))) "#
        + #"(?:the|this|that|my|our|their|your|these|those|an?) [a-z])"#,
      "$1 "
    ),
    (
      #"(^|[.!?] +)(Yeah|Okay|Well), I mean, (?=(?:I|we|they|you) (?:can|could|should|need|want|have|might) )"#,
      "$1$2, "
    ),
    // Require the restart capital here. In "follow, like or ..." it's an action.
    (
      #", like Or (?=(?:is there|are there|(?:can|could|should|would) (?:I|we|you|they)) [^.!?]{1,180}\?)"#,
      ", or "
    ),
    (
      #"(^|[.!?] +)Like (?=I (?:(?:want|need) (?:it|this|that)|really do)\b[^,.!?\n]*\.(?: |$))"#,
      "$1"
    ),
    (#"(?<!\S)([Ss]o) like in terms of "#, "$1 in terms of "),
    (
      #"(?<!\S)([Ff]rankly|[Hh]onestly|[Bb]ut then again), like "#
        + #"(?=I(?:['’]m| (?:learned|want|need|think))\b[^,.!?\n]*\.(?: |$))"#,
      "$1, "
    ),
    (
      #"(?<!\S)(get|have|use|need|want) a like (?=(?:larger|smaller|better|bigger|different|separate|physical) [a-z])"#,
      "$1 a "
    ),
    // Speech recognition often hears "SQL" as "sequel" before database or security terms.
    (
      #"(?i)\bsequel(?: and)? (?=(?:injections?|quer(?:y|ies)|databases?|tables?|servers?|schemas?|statements?|syntax|migrations?)\b)"#,
      "SQL "
    ),
    // American-accent ASR frequently drops the glottalized final "t" in negative
    // contractions ("can't" -> "can", "won't" -> "want", "couldn't" -> "could").
    // Repair only in unambiguous negative-only idioms, strict NPI clauses,
    // negative-evaluation "because" clauses, or ungrammatical "want + bare verb".
    (#"(?i)\bcan (seem to|help but)\b"#, "can't $1"),
    (#"(?i)\bcould (help but)\b"#, "couldn't $1"),
    (
      #"(?i)(?<!\bif )(?<!\bor )(?<!\bwhether )\b(I|we|you|they|he|she|it|this|that|there) can ([^.!?,;\n]{1,65}?\b(?:anymore|any longer|at all))\b"#,
      "$1 can't $2"
    ),
    (
      #"(?i)(?<!\bif )(?<!\bor )(?<!\bwhether )\b(I|we|you|they|he|she|it|this|that|there) can ((?!.*?\b(?:pick|choose|use|take|do|try|select|keep|get|have|want|need) either\b)[^.!?,;\n]{1,60}?\beither)(?=$|[.,!?;:]| +(?:but|and|so|because)\b)"#,
      "$1 can't $2"
    ),
    (
      #"(?i)\bcan ((?:be|have)\b[^.!?\n]{1,90}? because [^.!?\n]{1,70}?\b(?:awkward|weird|annoying|frustrating|broken|wrong|bad|terrible|horrible|awful|unsafe|insecure|unacceptable|impossible|useless|ridiculous|hindrance)\b)"#,
      "can't $1"
    ),
    (
      #"(?i)\b(I|we|you|they|he|she|it|this|that|app|keyboard|mac|phone|button|screen|mic|microphone|outlook|tailscale) want (?=(?:be|let|have|happen|go|do|make|take|give|show|send|open|close|post|paste|connect|reconnect|start|stop|run|load|save|stay|turn|allow|accept|appear|respond|register|even|ever|need|keep|get|come|feel|seem|become|matter|hurt|mind|last|fit)\b)"#,
      "$1 won't "
    ),
    (
      #"(?i)\b(it|this|that|app|keyboard|mac|phone|button|screen|mic|microphone|outlook|tailscale) want (work\b)"#,
      "$1 won't $2"
    ),
  ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

  static func isProse(_ text: String) -> Bool {
    !text.contains(where: \.isNewline)
      && literal.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil
  }

  // A rejected proposal can still confirm a local hesitation. Require four
  // unchanged words before the gap and two after, including punctuation. This
  // deliberately skips the start of a segment, which may cut a sentence in two.
  private static let hesitation = try! NSRegularExpression(
    pattern: #"(?<!\S)((?:\S+ ){4})("#
      + #"(?<= or )like,? (?=let['’]s )"#
      + #"|(?<= and )like (?=(?:it|there) (?:is|was)\b)"#
      + #"|(?<=, )like (?=if (?:there['’]s|you|we) )"#
      // "Like if you agree" can be a request. Require a conditional clause
      // followed by a subject or a question.
      + #"|(?<=[.!?] )Like (?=if (?:you|we|there['’]s) [^,.!?]+, "#
      + #"(?:(?:I|we|it|they|you|there)\b|[^.!?]+\?))"#
      + #"|(?<=[.!?] )You know, (?=even (?:if|though) )"#
      + #")(\S+ \S+)(?!\S)"#)
  private static let qualifier = try! NSRegularExpression(
    pattern: #"(?i)\b(?:no|not|never|without|unless|denies|denied|except|only|cannot)\b|n['’]t\b"#)

  static func removeConfirmedFillers(_ text: String, proposal: String) -> String {
    guard isProse(text), !text.contains(where: { "[]()/".contains($0) }) else { return text }
    let source = text as NSString
    let result = NSMutableString(string: text)
    let range = NSRange(location: 0, length: source.length)
    for match in hesitation.matches(in: text, range: range).reversed() {
      let left = source.substring(with: match.range(at: 1))
      guard qualifier.firstMatch(in: text, range: match.range(at: 1)) == nil else { continue }
      var right = source.substring(with: match.range(at: 3))
      if source.substring(with: match.range(at: 2)).first?.isUppercase == true {
        right = right.prefix(1).uppercased() + right.dropFirst()
      }
      let cleaned = left + right
      let evidence = " " + cleaned + " "
      let original = source.substring(with: match.range)
      guard (" " + proposal + " ").contains(evidence),
        !(" " + text + " ").contains(evidence), !proposal.contains(original),
        text.components(separatedBy: original).count == 2
      else { continue }
      result.replaceCharacters(in: match.range, with: cleaned)
    }
    return result as String
  }

  // Stutters and restarts, possibly across a hesitation. Words doubled for
  // emphasis or grammar, and spoken numbers, are never treated as stutters.
  private static let gap = #",? +(?:(?:um+|uh+|erm+|ehm+),? +)?"#
  private static let cutoff = #"(?: *[–—] *| *- +)"#
  // The filler pass may already have consumed the comma on both sides of "um".
  private static let retry = "(?:" + gap + "|" + cutoff + #"|(?:\.{3}|…) *|, +I mean,? +)"#
  private static let continuation = #"(?= +(?!(?:not|never|no|without)\b)[\p{L}\p{N}])"#
  private static let start = #"(?<![\p{L}\p{N}'’_./@+-])"#
  private static let end = #"(?![\p{L}\p{N}'’_]|[./@-]\w)"#
  private static let numbers =
    "zero|oh|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|million|billion"
  private static let meaningful =
    "(?!(?:very|really|so|no|yes|yeah|never|too|more|much|many|long|far|ha|go|bye|now|there|well|knock|blah|had|that|her|"
    + numbers + #")(?![\p{L}'’]))"#
  private static let spoken = "(?!(?:" + numbers + #")(?![\p{L}'’]))[\p{L}'’]+"#
  private static let fragment =
    meaningful + #"(?!(?:not|if|only|until|while|after|may|might|must)\b)(?-i:([a-z]{1,5}))"#

  private static func rule(_ pattern: String, _ template: String) -> (NSRegularExpression, String) {
    (try! NSRegularExpression(pattern: "(?i)" + start + pattern), template)
  }

  // Two to five words that open like a clause or phrase, ready to be restarted.
  private static let opening =
    #"((?:I|I['’]m|I['’]ve|we|we['’]re|you|they|he|she|it|it['’]s|can|could|would|should|will|the|this|my|our|what|how|where|when|why|if|there|do|to|in|on|for|with|so|but|is|and(?= +(?:then|I|we|you|they|the)\b))"#
    + "(?: +" + spoken + "){1,4})"

  private static let stutters = [
    // A cut-off syllable must be completed by the next word, possibly
    // after restarting the same lead-in: "Can you se- can you send it?"
    rule(
      #"((?:I|we|you|they|he|she|it|can|could|would|will|how|what) (?:[\p{L}'’]+ ){0,3})"#
        + fragment + cutoff + #"\1(?=\2(?-i:[a-z]))"#, "$1"),
    rule(fragment + #"(?-i:(?:- +\1)+(?=[a-z]))"#, "$1"),
    // Keep the modifier from the second attempt. Neither a changed verb
    // nor a different subject is enough evidence to discard the first.
    rule(
      #"((?:I|we|you|they) )(want|wanted|need|needed|plan|planned)(?: to)?"# + retry
        + #"\1((?:just|really|still|also|actually) \2 to )(?=\p{L})"#, "$1$3"),
    // The first attempt ends with a dangling article, not an object.
    // Leave "a" alone: the speaker might be naming a key or a grade.
    rule(
      opening + #" (?-i:the|an)"# + retry
        + #"\1 (?=(?:my|your|our|their|this|these|that|those|me|us|an?|the) )"#,
      "$1 "),
    // "Send it to John, I mean, send it to Sarah": the same opening, one new word.
    rule(
      #"((?:[\p{L}'’]+ +){3,5})[\p{L}'’]+, +(?:no,? wait|I mean|sorry|scratch that),? +\1(?=\p{L})"#,
      "$1"),
    // "Can you, can you send it". The sentence must carry on, so "I know, I know."
    // stays. Across a pause, only a restart that opens a clause counts: "If they
    // were, they were planning" repeats on purpose.
    rule(
      #"(?:^|(?<=[.!?,;] )|(?<=\b(?:and|so|but) ))"# + opening
        + "(?:" + retry + #"\1"# + end + ")+" + continuation,
      "$1"),
    rule(opening + #"(?: +\1"# + end + ")+" + continuation, "$1"),
    rule(
      #"(I|we|you|they|it|the|an|of|to|for|and|but|because|if|when|with|is|are|was|my|our|your|their|this|can|it['’]s|I['’]m|we['’]re|you['’]re|they['’]re)(?:"#
        + "(?:" + gap + "|" + cutoff + #")\1"# + end + ")+",
      "$1"),
    // Any other word needs a third attempt.
    rule(
      meaningful + #"([\p{L}'’]+)(?:"# + gap + #"\1"# + end + #"){2,}(?= +\p{L})"#, "$1"),
  ]
  // A single lowercase repeat is only evidence for checking a model's edit,
  // never enough for the rules to act alone.
  private static let doubled = rule(
    meaningful + #"([\p{L}'’]+)(?:"# + gap + #"(?-i:(?=\p{Ll}|I\b))\1"# + end + ")+", "$1")

  static func collapseStutters(_ text: String, includingDoubles: Bool = false) -> String {
    guard isProse(text) else { return text }
    let result = NSMutableString(string: text)
    Clean.apply(includingDoubles ? stutters + [doubled] : stutters, to: result)
    return result as String
  }

  static func apply(_ text: String) -> String {
    guard isProse(text) else { return text }
    let result = NSMutableString(string: text)
    Clean.apply(edits, to: result)
    return result as String
  }
}
