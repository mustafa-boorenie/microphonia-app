import SwiftUI
import UIKit

private final class Root: UIInputView, UIInputViewAudioFeedback {
  var enableInputClicksWhenVisible: Bool { true }
}

// A minimal typing and inline-dictation keyboard. Dictation captures audio directly
// in-place through an isolated WebKit media process and on-device SpeechAnalyzer so
// the user never jumps out of their current app.
class Keyboard: UIInputViewController, KeysDelegate {
  private let keys = KeysView()
  private let model = BarModel()
  private let inlineMic = InlineMic()
  private let barHeight: CGFloat = 48
  private var height: NSLayoutConstraint!

  private var plane = Typing.Plane.letters
  private var shift = Typing.Shift()
  private var spacing = Typing.Spacing()
  private var fieldID: UUID?
  private var fieldKind = Typing.Field.text
  // The text autocapitalisation last looked at. A late change report must not undo shift.
  private var capitalized: String??

  private var timer: Timer?
  private var visible = false

  // Inline dictation state (zero app switching).
  private enum InlinePhase: Equatable {
    case idle
    case starting
    case listening(since: Date)
    case transcribing
    case inserted
    case fallbackRequired
  }
  private var inlinePhase = InlinePhase.idle
  private var inlineDocument: UUID?
  private var inlineStart = Date()
  private var inlineTask: Task<Void, Never>?
  private var insertedClearTask: Task<Void, Never>?

  // Legacy host-app handoff & Action Button shortcut support.
  private struct Focus {
    let packet: Packet
    let document: UUID
    let context: Typing.DictationContext
  }
  private var focus: Focus?
  private var request = ""
  private var document: UUID?
  private var context: Typing.DictationContext?
  private struct Insertion {
    let document: UUID
    let original: Typing.DictationContext
    let text: String
    let deadline: TimeInterval
  }
  private var insertion: Insertion?
  private var style =
    UserDefaults.standard.string(forKey: "style").flatMap(Style.init) ?? .veryCasual
  private var sent = Date.distantPast
  private var listening: Date?
  private var message = ""
  private var showUntil = Date.distantPast
  private var finishing = false

  private let successHaptic = UINotificationFeedbackGenerator()

  private static let decoder: SwipeDecoder? = {
    guard let url = Bundle.main.url(forResource: "English", withExtension: "txt"),
      let words = try? String(contentsOf: url, encoding: .utf8)
    else { return nil }
    return SwipeDecoder(words: words)
  }()
  private struct Swipe {
    let document: UUID
    let before: String
    let after: String?
    let inserted: String
    let words: [String]
  }
  private var lastSwipe: Swipe?

  override func loadView() {
    let root = Root(frame: .zero, inputViewStyle: .keyboard)
    root.allowsSelfSizing = true
    view = root
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    // The transcribe button replaces the system's own dictation key.
    hasDictationKey = true
    inlineMic.attach(to: view)
    keys.delegate = self
    keys.globe.addTarget(
      self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
    let bar = UIHostingController(
      rootView: Bar(
        model: model,
        activate: { [weak self] in self?.activateFallback() },
        toggle: { [weak self] in self?.toggle() },
        cancel: { [weak self] in
          self?.abort()
          self?.refresh()
        },
        choose: { [weak self] in self?.choose($0) },
        replace: { [weak self] in self?.replaceSwipe(with: $0) },
        setMicMinutes: { [weak self] minutes in
          guard let self, self.hasFullAccess else { return }
          Bridge.send(Packet(id: UUID().uuidString, value: "mic:\(minutes)"), "cmd")
        }))
    bar.view.backgroundColor = .clear
    addChild(bar)
    // Keys go above the bar so the top row's key preview can rise over it.
    for child in [bar.view!, keys] {
      child.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(child)
    }
    bar.didMove(toParent: self)
    height = view.heightAnchor.constraint(equalToConstant: barHeight + 216)
    height.priority = UILayoutPriority(999)
    let sides = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      bar.view.topAnchor.constraint(equalTo: view.topAnchor),
      bar.view.leadingAnchor.constraint(equalTo: sides.leadingAnchor),
      bar.view.trailingAnchor.constraint(equalTo: sides.trailingAnchor),
      keys.topAnchor.constraint(equalTo: bar.view.bottomAnchor),
      keys.leadingAnchor.constraint(equalTo: sides.leadingAnchor),
      keys.trailingAnchor.constraint(equalTo: sides.trailingAnchor),
      keys.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      bar.view.heightAnchor.constraint(equalToConstant: barHeight), height,
    ])
  }

  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    let pad = traitCollection.userInterfaceIdiom == .pad
    let landscape = traitCollection.verticalSizeClass == .compact
      || (pad && view.bounds.width > 900)
    let keyHeight: CGFloat = pad ? (landscape ? 290 : 254) : (landscape ? 162 : 216)
    let total = barHeight + keyHeight
    if height.constant != total { height.constant = total }
    render()
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    fieldID = nil
    adopt()
    refresh()
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    visible = true
    if hasFullAccess && textDocumentProxy.isSecureTextEntry != true {
      inlineMic.prewarmIfNeeded()
      successHaptic.prepare()
    }
    timer?.invalidate()
    refresh()
    // Keep lightweight polling only for Action Button shortcuts / armed host sessions.
    timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    }
  }

  override func viewWillDisappear(_ animated: Bool) {
    visible = false
    timer?.invalidate()
    timer = nil
    withdrawFocus()
    lastSwipe = nil
    keys.cancelTouches()
    cancelInline(clearMessage: true)
    inlineMic.teardown()
    if insertion != nil { finishInsertion(confirmed: false) }
    abortHostRequest()
    super.viewWillDisappear(animated)
  }

  override func didReceiveMemoryWarning() {
    super.didReceiveMemoryWarning()
    if inlinePhase == .idle || inlinePhase == .fallbackRequired {
      inlineMic.teardown()
    }
  }

  override func textDidChange(_ textInput: UITextInput?) {
    super.textDidChange(textInput)
    fieldChanged()
    adopt()
  }

  override func selectionDidChange(_ textInput: UITextInput?) {
    super.selectionDidChange(textInput)
    fieldChanged()
    if lastSwipe != nil && currentSwipe == nil { clearSwipe() }
  }

  // MARK: Field

  private var field: Typing.Field {
    switch textDocumentProxy.keyboardType ?? .default {
    case .emailAddress: return .email
    case .URL: return .url
    case .webSearch: return .search
    case .twitter: return .twitter
    case .numberPad, .decimalPad, .asciiCapableNumberPad, .numbersAndPunctuation: return .number
    default: return .text
    }
  }

  private var capitalization: Typing.Capitalization {
    switch textDocumentProxy.autocapitalizationType ?? .sentences {
    case .none: return .none
    case .words: return .words
    case .allCharacters: return .all
    default: return .sentences
    }
  }

  private var returnTitle: String? {
    switch textDocumentProxy.returnKeyType ?? .default {
    case .go: return "go"
    case .google, .search, .yahoo: return "search"
    case .join: return "join"
    case .next: return "next"
    case .route: return "route"
    case .send: return "send"
    case .done: return "done"
    case .continue: return "continue"
    case .emergencyCall: return "emergency"
    default: return nil
    }
  }

  private var returnEnabled: Bool {
    textDocumentProxy.enablesReturnKeyAutomatically != true || textDocumentProxy.hasText
  }

  // UIKit declares this UUID nonnull, but the proxy can return nil during a
  // field transition. Read the Objective-C object before Swift bridges it.
  private var documentID: UUID? {
    textDocumentProxy.perform(#selector(getter: UITextDocumentProxy.documentIdentifier))?
      .takeUnretainedValue() as? UUID
  }

  // A different field starts on its own plane with fresh shift and spacing.
  private func adopt() {
    let id = documentID
    let kind = field
    if id != fieldID || kind != fieldKind {
      fieldID = id
      fieldKind = kind
      plane = kind == .number ? .numbers : .letters
      shift = Typing.Shift()
      spacing = Typing.Spacing()
      capitalized = nil
    }
    let appearance: UIUserInterfaceStyle =
      textDocumentProxy.keyboardAppearance == .dark ? .dark : .unspecified
    if view.overrideUserInterfaceStyle != appearance {
      view.overrideUserInterfaceStyle = appearance
    }
    textChanged()
  }

  private func textChanged() {
    if lastSwipe != nil && currentSwipe == nil { clearSwipe() }
    let before = textDocumentProxy.documentContextBeforeInput
    if capitalized != .some(before) {
      capitalized = .some(before)
      shift.automatic(Typing.capitalizes(capitalization, before: before))
    }
    render()
  }

  private func render() {
    keys.render(
      plane: plane, field: fieldKind, globe: needsInputModeSwitchKey, shift: shift.state,
      returnTitle: returnTitle, returnEnabled: returnEnabled)
  }

  // MARK: Typing

  private var currentSwipe: Swipe? {
    guard let swipe = lastSwipe, swipe.document == documentID,
      textDocumentProxy.isSecureTextEntry != true,
      (textDocumentProxy.selectedText ?? "").isEmpty,
      textDocumentProxy.documentContextBeforeInput == swipe.before,
      textDocumentProxy.documentContextAfterInput == swipe.after
    else { return nil }
    return swipe
  }

  private func clearSwipe() {
    guard lastSwipe != nil else { return }
    lastSwipe = nil
    var content = model.content
    content.words = []
    model.show(content)
  }

  func swipe(_ path: [CGPoint], holdingShift: Bool) -> Bool {
    guard textDocumentProxy.isSecureTextEntry != true,
      let matches = Self.decoder?.candidates(for: path), !matches.isEmpty
    else { return false }
    let words = matches.map { word in
      if shift.state == .locked || capitalization == .all { return word.uppercased() }
      if holdingShift || shift.active { return word.prefix(1).uppercased() + word.dropFirst() }
      return word
    }
    let text = Typing.joined(
      words[0], after: textDocumentProxy.documentContextBeforeInput, field: fieldKind)
    insertSwipe(text, choices: words)
    return true
  }

  private func insertSwipe(_ text: String, choices: [String]) {
    withdrawFocus()
    lastSwipe = nil
    showUntil = .distantPast
    textDocumentProxy.insertText(text)
    spacing.other()
    shift.typed()
    textChanged()
    if let id = documentID, let before = textDocumentProxy.documentContextBeforeInput,
      before.hasSuffix(text)
    {
      lastSwipe = Swipe(
        document: id, before: before, after: textDocumentProxy.documentContextAfterInput,
        inserted: text, words: choices)
    }
    refresh()
  }

  private func replaceSwipe(with word: String) {
    guard let swipe = currentSwipe, swipe.words.contains(word) else {
      clearSwipe()
      return
    }
    keys.feedback()
    if word == swipe.words.first { return }
    withdrawFocus()
    lastSwipe = nil
    let prefix = swipe.inserted.hasPrefix(" ") ? " " : ""
    for _ in swipe.inserted { textDocumentProxy.deleteBackward() }
    insertSwipe(prefix + word, choices: [word] + swipe.words.filter { $0 != word })
  }

  private func willEdit() {
    clearSwipe()
    withdrawFocus()
  }

  func type(_ text: String, holdingShift: Bool) {
    let upper = plane == .letters && text.count == 1 && (shift.active || holdingShift)
    let prefix = text.first?.isLetter == true && currentSwipe != nil ? " " : ""
    willEdit()
    textDocumentProxy.insertText(prefix + (upper ? text.uppercased() : text))
    spacing.other()
    if plane != .letters && text == "'" { plane = .letters }
    if holdingShift {
      render()
    } else {
      shift.typed()
      textChanged()
    }
  }

  func space() {
    willEdit()
    let before = textDocumentProxy.documentContextBeforeInput
    let now = ProcessInfo.processInfo.systemUptime
    if spacing.space(at: now, before: before, field: fieldKind) {
      textDocumentProxy.deleteBackward()
      textDocumentProxy.insertText(". ")
    } else {
      textDocumentProxy.insertText(" ")
    }
    if fieldKind != .number { plane = .letters }
    textChanged()
  }

  func enter() {
    guard returnEnabled else { return }
    willEdit()
    textDocumentProxy.insertText("\n")
    spacing.other()
    if fieldKind != .number { plane = .letters }
    textChanged()
  }

  func deleteBackward() {
    let count = currentSwipe?.words.first?.count ?? 1
    willEdit()
    for _ in 0..<count { textDocumentProxy.deleteBackward() }
    spacing.other()
    textChanged()
  }

  func deleteWord() {
    willEdit()
    for _ in 0..<Typing.wordLength(before: textDocumentProxy.documentContextBeforeInput) {
      textDocumentProxy.deleteBackward()
    }
    spacing.other()
    textChanged()
  }

  func moveCursor(_ characters: Int) {
    willEdit()
    textDocumentProxy.adjustTextPosition(byCharacterOffset: characters)
    spacing.other()
  }

  func shiftDown(at time: TimeInterval) {
    shift.tap(at: time)
    render()
  }

  func shiftUp(typed: Bool) {
    guard typed else { return }
    capitalized = nil
    textChanged()
  }

  func show(_ plane: Typing.Plane) {
    clearSwipe()
    self.plane = plane
    render()
  }

  // MARK: Dictation

  private var dictationContext: Typing.DictationContext? {
    let proxy = textDocumentProxy
    guard proxy.isSecureTextEntry != true else { return nil }
    // Rich web composers (e.g. Outlook iOS with an email signature below a blank line)
    // report hasText == true while before/after/selection are empty on the current line.
    return Typing.DictationContext(
      before: proxy.documentContextBeforeInput, after: proxy.documentContextAfterInput,
      selection: proxy.selectedText, hasText: proxy.hasText)
  }

  private var liveDocument: UUID? {
    guard visible, viewIfLoaded?.window?.isHidden == false, hasFullAccess,
      textDocumentProxy.isSecureTextEntry != true
    else { return nil }
    return documentID
  }

  private func withdrawFocus() {
    guard let focus else { return }
    self.focus = nil
    if hasFullAccess { _ = Bridge.take("focus", matching: focus.packet.id) }
  }

  private func fieldChanged() {
    withdrawFocus()
    // For inline dictation, only cancel if the user actually moved to a different text field.
    if inlinePhase != .idle && inlinePhase != .inserted && inlinePhase != .fallbackRequired,
      let target = inlineDocument, let current = documentID, current != target
    {
      cancelInline(clearMessage: true)
      refresh()
      return
    }
    if !request.isEmpty, liveDocument != document || dictationContext != context {
      abortHostRequest("field changed.")
      refresh()
    }
  }

  private func updateFocus(state: String) {
    guard inlinePhase == .idle, insertion == nil, let id = liveDocument else {
      withdrawFocus()
      return
    }
    if let focus, focus.document != id || abs(focus.packet.date.timeIntervalSinceNow) > 3 {
      withdrawFocus()
    }
    if state == "Recording" || state == "Busy" {
      guard let focus, let offer = Bridge.peek("shortcut"), offer.value == focus.packet.id,
        UUID(uuidString: offer.id) != nil, abs(offer.date.timeIntervalSinceNow) <= 3
      else { return }
      guard focus.context == dictationContext else {
        withdrawFocus()
        return
      }
      guard Bridge.take("shortcut", matching: offer.id) != nil else { return }
      withdrawFocus()
      document = id
      context = focus.context
      request = offer.id
      sent = offer.date
      listening = offer.date
      lastSwipe = nil
      showUntil = .distantPast
      return
    }
    if let focus, abs(focus.packet.date.timeIntervalSinceNow) < 1 { return }
    guard let current = dictationContext else {
      withdrawFocus()
      return
    }
    if let focus, focus.context != current { withdrawFocus() }
    let packet = Packet(
      id: focus?.packet.id ?? UUID().uuidString, value: "visible", style: style.rawValue)
    focus = Focus(packet: packet, document: id, context: current)
    Bridge.send(packet, "focus")
  }

  private func choose(_ style: Style) {
    withdrawFocus()
    self.style = style
    UserDefaults.standard.set(style.rawValue, forKey: "style")
    refresh()
  }

  private func resetHost(_ feedback: String?) {
    request = ""
    document = nil
    context = nil
    listening = nil
    finishing = false
    if let feedback { notify(feedback) }
  }

  private func notify(_ feedback: String, duration: TimeInterval = 2.6) {
    message = feedback
    showUntil = Date().addingTimeInterval(duration)
  }

  private func abort() {
    keys.feedback()
    if inlinePhase != .idle && inlinePhase != .fallbackRequired {
      cancelInline(clearMessage: true)
      return
    }
    abortHostRequest(nil)
  }

  private func abortHostRequest(_ feedback: String? = nil) {
    guard !request.isEmpty else { return }
    if hasFullAccess { Bridge.send(Packet(id: request, value: "cancel"), "cmd") }
    resetHost(feedback)
  }

  private func activateFallback() {
    keys.feedback()
    lastSwipe = nil
    insertion = nil
    inlinePhase = .idle
    #if APP_STORE
      notify("allow mic in microphonia app.", duration: 3.5)
    #endif
    refresh()
  }

  private func toggle() {
    guard hasFullAccess, textDocumentProxy.isSecureTextEntry != true else { return }
    // If an Action Button or host-app recording is active, stop it cleanly.
    if !request.isEmpty {
      guard !finishing else { return }
      keys.feedback()
      finishing = true
      sent = Date()
      Bridge.send(Packet(id: request, value: "stop"), "cmd")
      refresh()
      return
    }

    switch inlinePhase {
    case .listening:
      stopInline()
    case .starting, .transcribing:
      return
    case .idle, .inserted, .fallbackRequired:
      startInline()
    }
  }

  // MARK: Inline Dictation (In-Place, No App Switch)

  private func startInline() {
    guard let doc = liveDocument else {
      notify("tap a text field first.")
      refresh()
      return
    }
    insertedClearTask?.cancel()
    insertedClearTask = nil
    inlineTask?.cancel()
    lastSwipe = nil
    insertion = nil
    showUntil = .distantPast
    message = ""
    withdrawFocus()

    keys.feedback(style: .medium)
    inlineDocument = doc
    inlinePhase = .starting
    model.liveLevel = 0
    refresh()

    let snapshot = Bridge.loadKeyboardSnapshot()
    let rawLang = snapshot?.language ?? Bridge.defaults.string(forKey: "speechLanguage") ?? SpeechLanguage.english.rawValue
    let configured = SpeechLanguage(rawValue: rawLang) ?? .english
    let fallbackLang = snapshot.flatMap { SpeechLanguage(rawValue: $0.previousLanguage) } ?? .english
    let effectiveLanguage = configured == .automatic ? fallbackLang : configured
    let useDictation = snapshot?.useDictation ?? false

    var localLibrary = Library()
    if let snapshot {
      localLibrary.terms = snapshot.terms
    }
    let vocabulary = DeveloperVocabulary.hints(
      localLibrary.vocabulary(for: style), style: style, coding: false)

    inlineTask = Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        try await self.inlineMic.start(
          language: effectiveLanguage,
          useDictation: useDictation,
          vocabulary: vocabulary
        ) { [weak self] level in
          self?.model.liveLevel = level
        }
        guard !Task.isCancelled, self.inlinePhase == .starting else { return }
        self.inlineStart = Date()
        self.inlinePhase = .listening(since: self.inlineStart)
        self.refresh()
      } catch is CancellationError {
        return
      } catch InlineMic.Failure.permissionDenied {
        guard self.inlinePhase == .starting else { return }
        self.inlinePhase = .fallbackRequired
        self.inlineDocument = nil
        self.refresh()
      } catch InlineMic.Failure.unavailable(let reason) {
        guard self.inlinePhase == .starting else { return }
        if self.isHostAwake {
          self.inlinePhase = .idle
          self.inlineDocument = nil
          self.startHostRequest()
        } else {
          self.inlinePhase = .fallbackRequired
          self.inlineDocument = nil
          self.notify(reason, duration: 3.5)
          self.refresh()
        }
      } catch {
        guard self.inlinePhase == .starting else { return }
        if self.isHostAwake {
          self.inlinePhase = .idle
          self.inlineDocument = nil
          self.startHostRequest()
        } else {
          self.inlinePhase = .fallbackRequired
          self.inlineDocument = nil
          self.notify(error.localizedDescription, duration: 3.5)
          self.refresh()
        }
      }
    }
  }

  private func stopInline() {
    guard case .listening = inlinePhase else { return }
    keys.feedback(style: .light)
    inlinePhase = .transcribing
    model.liveLevel = 0
    refresh()

    let targetDoc = inlineDocument
    let chosenStyle = style
    let duration = max(0.1, Date().timeIntervalSince(inlineStart))
    let snapshot = Bridge.loadKeyboardSnapshot()
    var localLibrary = Library()
    if let snapshot {
      localLibrary.terms = snapshot.terms
    }
    let rawLang = snapshot?.language ?? Bridge.defaults.string(forKey: "speechLanguage") ?? SpeechLanguage.english.rawValue
    let configured = SpeechLanguage(rawValue: rawLang) ?? .english
    let effectiveLanguage = configured == .automatic
      ? (snapshot.flatMap { SpeechLanguage(rawValue: $0.previousLanguage) } ?? .english)
      : configured

    inlineTask?.cancel()
    inlineTask = Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        let raw = try await self.inlineMic.stop()
        guard !Task.isCancelled, self.inlinePhase == .transcribing else { return }
        let cleaned: String
        let engine: String
        if effectiveLanguage != .english || chosenStyle == .verbatim {
          cleaned = raw
          engine = "Verbatim"
        } else {
          let edited = OpenWhispr.basicEdit(raw, style: chosenStyle, library: localLibrary)
          cleaned = edited.text
          engine = edited.engine
        }
        guard self.liveDocument == targetDoc, !cleaned.isEmpty else {
          self.inlinePhase = .idle
          self.inlineDocument = nil
          self.refresh()
          return
        }
        let joined = Typing.joined(
          cleaned, after: self.textDocumentProxy.documentContextBeforeInput, field: self.fieldKind)
        self.textDocumentProxy.insertText(joined)
        self.spacing.other()
        self.textChanged()
        self.successHaptic.notificationOccurred(.success)
        self.successHaptic.prepare()

        var entry = Entry(
          id: UUID(), raw: raw, text: cleaned, pending: false,
          dictatedStyle: chosenStyle, seconds: duration, cleanupEngine: engine)
        entry.destination = "Keyboard"
        Bridge.appendKeyboardHistory(entry)

        self.inlineDocument = nil
        self.inlinePhase = .inserted
        self.refresh()

        self.insertedClearTask?.cancel()
        self.insertedClearTask = Task { @MainActor [weak self] in
          try? await Task.sleep(for: .milliseconds(850))
          guard let self, !Task.isCancelled, self.inlinePhase == .inserted else { return }
          self.inlinePhase = .idle
          self.refresh()
        }
      } catch is CancellationError {
        return
      } catch InlineMic.Failure.noSpeech {
        guard self.inlinePhase == .transcribing else { return }
        self.inlinePhase = .idle
        self.inlineDocument = nil
        self.notify("no speech detected.", duration: 1.8)
        self.refresh()
      } catch InlineMic.Failure.unavailable(let reason) {
        guard self.inlinePhase == .transcribing else { return }
        self.inlinePhase = .idle
        self.inlineDocument = nil
        self.notify(reason, duration: 3.0)
        self.refresh()
      } catch {
        guard self.inlinePhase == .transcribing else { return }
        self.inlinePhase = .idle
        self.inlineDocument = nil
        self.notify("speech error. try again.", duration: 2.5)
        self.refresh()
      }
    }
  }

  private func cancelInline(clearMessage: Bool) {
    inlineTask?.cancel()
    inlineTask = nil
    insertedClearTask?.cancel()
    insertedClearTask = nil
    inlineMic.cancel()
    model.liveLevel = 0
    inlineDocument = nil
    if inlinePhase != .fallbackRequired {
      inlinePhase = .idle
    }
    if clearMessage {
      message = ""
      showUntil = .distantPast
    }
  }

  // MARK: Host-App & Action Button Fallback

  private var isHostAwake: Bool {
    hasFullAccess
      && abs(Date().timeIntervalSince1970 - Bridge.defaults.double(forKey: "beat")) < 2
  }

  private func startHostRequest() {
    guard let id = liveDocument, let current = dictationContext else {
      notify("tap a text field first.")
      refresh()
      return
    }
    withdrawFocus()
    document = id
    context = current
    request = UUID().uuidString
    sent = Date()
    Bridge.send(Packet(id: request, value: "start", style: style.rawValue), "cmd")
    refresh()
  }

  private func insertHostResult(_ result: Packet) {
    guard let id = liveDocument, document == id,
      abs(result.date.timeIntervalSinceNow) < 30, let context
    else {
      resetHost("field changed.")
      return
    }
    let text = Typing.joined(result.value, after: context.before, field: fieldKind)
    resetHost(nil)
    insertion = Insertion(
      document: id, original: context, text: text,
      deadline: ProcessInfo.processInfo.systemUptime + 1)
    textDocumentProxy.insertText(text)
    spacing.other()
    textChanged()
    successHaptic.notificationOccurred(.success)
  }

  private func checkInsertion() {
    guard let insertion else { return }
    guard hasFullAccess, documentID == insertion.document, textDocumentProxy.isSecureTextEntry != true
    else {
      finishInsertion(confirmed: false)
      return
    }
    if dictationContext?.confirmsInsertion(insertion.text, from: insertion.original) == true {
      finishInsertion(confirmed: true)
    } else if ProcessInfo.processInfo.systemUptime >= insertion.deadline {
      finishInsertion(confirmed: false)
    }
  }

  private func finishInsertion(confirmed: Bool) {
    insertion = nil
    if lastSwipe == nil && !confirmed {
      notify("check history in microphonia.", duration: 2.2)
    }
  }

  private func refresh() {
    checkInsertion()
    let awake = isHostAwake
    let state = awake ? (Bridge.defaults.string(forKey: "state") ?? "") : ""
    let elapsed = Date().timeIntervalSince(sent)

    if inlinePhase == .idle {
      if request.isEmpty {
        updateFocus(state: state)
      } else if liveDocument != document {
        abortHostRequest("field changed.")
      } else if let result = Bridge.take("result", matching: request) {
        if result.style == "error" {
          resetHost("try again.")
        } else {
          insertHostResult(result)
        }
      } else if !awake || (state == "Ready" && elapsed > 3) {
        abortHostRequest("session ended.")
      } else if finishing && state == "Recording" && elapsed > 2 {
        finishing = false
        notify("tap stop again.")
      }
    }

    let hostPending = !request.isEmpty
    if hostPending && state == "Recording" && listening == nil { listening = Date() }

    let mode: BarModel.Mode
    let cancellable: Bool
    if !hasFullAccess {
      mode = .locked
      cancellable = false
    } else if textDocumentProxy.isSecureTextEntry == true {
      mode = .secure
      cancellable = false
    } else if hostPending {
      cancellable = true
      if finishing || (state != "Recording" && listening != nil) {
        mode = .transcribing
      } else if let listening {
        mode = .listening(since: listening)
      } else {
        mode = .starting
      }
    } else {
      switch inlinePhase {
      case .idle:
        mode = .ready
        cancellable = false
      case .starting:
        mode = .starting
        cancellable = true
      case .listening(let since):
        mode = .listening(since: since)
        cancellable = true
      case .transcribing:
        mode = .transcribing
        cancellable = true
      case .inserted:
        mode = .inserted
        cancellable = false
      case .fallbackRequired:
        mode = .fallbackRequired
        cancellable = false
      }
    }

    let feedback = showUntil > Date() && !message.isEmpty ? message : nil
    keys.enabled = !cancellable
    let language = hasFullAccess
      ? Bridge.defaults.string(forKey: "speechLanguage").flatMap(SpeechLanguage.init(rawValue:))
      : nil
    model.show(
      BarModel.Content(
        mode: mode,
        message: feedback,
        style: style,
        language: language ?? .english,
        cancellable: cancellable,
        words: cancellable ? [] : (lastSwipe?.words ?? []),
        hostArmed: awake && state == "Ready"))
  }
}
