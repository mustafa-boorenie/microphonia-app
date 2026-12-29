import SwiftUI
import UIKit

private final class Root: UIInputView, UIInputViewAudioFeedback {
  var enableInputClicksWhenVisible: Bool { true }
}

// A typing keyboard with a transcribe button. Extensions cannot record and have little memory,
// so recording, recognition and cleanup stay in the app, reached through the app group.
class Keyboard: UIInputViewController, KeysDelegate {
  private let keys = KeysView()
  private let model = BarModel()
  private let barHeight: CGFloat = 44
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
  // Only the random token, its timestamp and style cross the app-group boundary.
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
  #if !APP_STORE
    private var opening: Date?
  #endif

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
    keys.delegate = self
    keys.globe.addTarget(
      self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
    let bar = UIHostingController(
      rootView: Bar(
        model: model, activate: { [weak self] in self?.activate() },
        toggle: { [weak self] in self?.toggle() },
        cancel: { [weak self] in
          self?.abort()
          self?.refresh()
        },
        choose: { [weak self] in self?.choose($0) },
        replace: { [weak self] in self?.replaceSwipe(with: $0) },
        setMicMinutes: { [weak self] minutes in
          guard let self, self.hasFullAccess, self.model.content.mode == .ready else { return }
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
    let landscape = traitCollection.verticalSizeClass == .compact
    let total = barHeight + (landscape ? 162 : 216)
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
    timer?.invalidate()
    refresh()
    timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    }
  }

  override func viewWillDisappear(_ animated: Bool) {
    visible = false
    timer?.invalidate()
    withdrawFocus()
    #if !APP_STORE
      opening = nil
    #endif
    lastSwipe = nil
    keys.cancelTouches()
    if insertion != nil { finishInsertion(confirmed: false) }
    abort()
    super.viewWillDisappear(animated)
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

  // A suggestion can replace only our most recent insertion at the original cursor.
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
    #if !APP_STORE
      opening = nil
    #endif
    textDocumentProxy.insertText(text)
    spacing.other()
    shift.typed()
    textChanged()
    if let id = documentID, let before = textDocumentProxy.documentContextBeforeInput,
      before.hasSuffix(text) {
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

  // UIKit need not report edits made by this keyboard back to its delegate.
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
    // Keep the word boundary so a tapped correction won't join the preceding word.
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
    let before = proxy.documentContextBeforeInput
    let after = proxy.documentContextAfterInput
    let selection = proxy.selectedText
    let hasText = proxy.hasText
    // An empty field is valid. A nonempty field hiding all context cannot bind a cursor.
    guard !hasText || before?.isEmpty == false || after?.isEmpty == false
      || selection?.isEmpty == false
    else { return nil }
    return Typing.DictationContext(
      before: before, after: after, selection: selection, hasText: hasText)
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
    if !request.isEmpty, liveDocument != document || dictationContext != context {
      abort("field changed. dictation cancelled.")
      refresh()
    }
  }

  // Called only when no request is in progress. A heartbeat alone never binds a recording.
  private func updateFocus(state: String) {
    guard insertion == nil, let id = liveDocument else {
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
      // Consuming the offer acknowledges this exact recording to the host.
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

  private func reset(_ feedback: String) {
    request = ""
    document = nil
    context = nil
    listening = nil
    finishing = false
    notify(feedback)
  }

  private func notify(_ feedback: String) {
    message = feedback
    showUntil = Date().addingTimeInterval(4)
  }

  private func abort(_ feedback: String = "cancelled.") {
    guard !request.isEmpty else { return }
    if hasFullAccess { Bridge.send(Packet(id: request, value: "cancel"), "cmd") }
    reset(feedback)
  }

  private func activate() {
    keys.feedback()
    lastSwipe = nil
    insertion = nil
    #if APP_STORE
      notify("or open microphonia. → dictation.\ntap the keyboard icon, then return.")
    #else
      opening = Date()
      showUntil = .distantPast
    #endif
    refresh()
  }

  private func toggle() {
    guard hasFullAccess, !finishing, textDocumentProxy.isSecureTextEntry != true else { return }
    if request.isEmpty {
      // A shortcut may have started since the ready button was drawn.
      refresh()
      guard request.isEmpty, model.content.mode == .ready else { return }
    }
    keys.feedback()
    lastSwipe = nil
    insertion = nil
    sent = Date()
    showUntil = .distantPast
    if request.isEmpty {
      guard let id = liveDocument, let current = dictationContext else {
        notify("tap the text field, then speak again.")
        refresh()
        return
      }
      withdrawFocus()
      document = id
      context = current
      request = UUID().uuidString
      keys.enabled = false
      Bridge.send(Packet(id: request, value: "start", style: style.rawValue), "cmd")
    } else {
      finishing = true
      Bridge.send(Packet(id: request, value: "stop"), "cmd")
    }
    refresh()
  }

  private func insert(_ result: Packet) {
    guard let id = liveDocument, document == id,
      abs(result.date.timeIntervalSinceNow) < 30, let context, context == dictationContext
    else {
      reset("field changed. copy from history in microphonia.")
      return
    }
    let text = Typing.joined(result.value, after: context.before, field: fieldKind)
    reset("checking insertion…")
    insertion = Insertion(
      document: id, original: context, text: text,
      deadline: ProcessInfo.processInfo.systemUptime + 1)
    textDocumentProxy.insertText(text)
    spacing.other()
    textChanged()
  }

  // insertText has no receipt. Poll only for readback; a second write could duplicate the text.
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
    if lastSwipe == nil {
      notify(confirmed ? "inserted." : "couldn’t verify insertion. check history in microphonia.")
    }
  }

  private func refresh() {
    checkInsertion()
    // The app writes a heartbeat while it holds the mic.
    let awake =
      hasFullAccess
      && abs(Date().timeIntervalSince1970 - Bridge.defaults.double(forKey: "beat")) < 2
    let state = awake ? (Bridge.defaults.string(forKey: "state") ?? "") : ""
    let elapsed = Date().timeIntervalSince(sent)
    if request.isEmpty {
      updateFocus(state: state)
    } else if liveDocument != document {
      abort("field changed. dictation cancelled.")
    } else if let result = Bridge.take("result", matching: request) {
      if result.style == "error" {
        reset("no dictation. please try again.")
      } else {
        insert(result)
      }
    } else if !awake || (state == "Ready" && elapsed > 3) {
      abort("session ended. check history in microphonia.")
    } else if finishing && state == "Recording" && elapsed > 2 {
      finishing = false
      notify("still recording. tap done again.")
    }
    let pending = !request.isEmpty
    if pending && state == "Recording" && listening == nil { listening = Date() }
    let mode: BarModel.Mode
    if !hasFullAccess {
      mode = .locked
    } else if textDocumentProxy.isSecureTextEntry == true {
      mode = .secure
    } else if pending {
      if finishing || (state != "Recording" && listening != nil) {
        mode = .transcribing
      } else if let listening {
        mode = .listening(since: listening)
      } else {
        mode = .starting
      }
    } else if !awake {
      mode = .asleep
    } else {
      mode = state == "Ready" ? .ready : .busy
    }
    var feedback = showUntil > Date() ? message : nil
    #if !APP_STORE
      if mode != .asleep { opening = nil }
      if let opening {
        feedback = Date().timeIntervalSince(opening) < 1.5
          ? "opening microphonia…"
          : "open microphonia. → dictation. tap the keyboard icon."
      }
    #endif
    keys.enabled = !pending
    let language = hasFullAccess
      ? Bridge.defaults.string(forKey: "speechLanguage").flatMap(SpeechLanguage.init(rawValue:))
      : nil
    model.show(
      BarModel.Content(
        mode: mode, message: feedback, style: style, language: language ?? .english,
        cancellable: pending, words: lastSwipe?.words ?? []))
  }
}
