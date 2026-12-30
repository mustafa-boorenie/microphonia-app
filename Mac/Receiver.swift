import AppKit
import ApplicationServices
import Carbon.HIToolbox
import LocalLLM
import Network
import Security

@MainActor struct Target {
  private enum Field {
    case other(AXUIElement, EditorInput, window: AXUIElement?)
    case own(NSTextView)
    case terminal(window: AXUIElement)
  }
  private let field: Field
  let pid: pid_t
  let selection: CFRange?
  let bundle: String
  private static let terminals: Set = [
    "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
    "net.kovidgoyal.kitty", "com.github.wez.wezterm", "org.alacritty",
  ]
  private static let editors: Set = [
    "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.vscodium",
    "com.todesktop.230313mzl4w4u92", // Cursor
    "com.exafunction.windsurf", "com.openai.codex", "com.apple.dt.Xcode",
    "dev.zed.Zed", "com.sublimetext.4", "com.google.android.studio",
  ]
  private static let chromiumBrowsers: Set = [
    "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser",
    "company.thebrowser.Browser", "org.chromium.Chromium", "com.vivaldi.Vivaldi",
    "com.operasoftware.Opera",
  ]
  private static let manualAXApps: Set = [
    "com.openai.codex", "com.microsoft.teams2", "com.microsoft.VSCode",
    "com.microsoft.VSCodeInsiders", "com.vscodium", "com.todesktop.230313mzl4w4u92",
    "com.exafunction.windsurf", "com.tinyspeck.slackmacgap", "com.hnc.Discord",
    "notion.id", "md.obsidian", "com.anthropic.claudefordesktop", "com.microsoft.Outlook",
  ]
  var isCoding: Bool {
    Self.terminals.contains(bundle) || Self.editors.contains(bundle)
      || bundle.hasPrefix("com.jetbrains.")
  }
  // Chromium and Electron populate web/editor AX trees asynchronously. Ask before
  // the first hotkey, not after recording, when the original cursor is unknowable.
  static func prepareEditor(_ app: NSRunningApplication?) {
    guard let app, let bundle = app.bundleIdentifier, AXIsProcessTrusted() else { return }
    let needsEnhanced =
      chromiumBrowsers.contains(bundle) || bundle.hasPrefix("com.google.Chrome.app.")
      || bundle.hasPrefix("com.microsoft.edgemac.app.") || bundle == "com.microsoft.Outlook"
    let needsManual = manualAXApps.contains(bundle) || needsEnhanced
    guard needsEnhanced || needsManual else { return }
    let owner = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(owner, 1.0)
    if needsManual {
      AXUIElementSetAttributeValue(owner, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }
    if needsEnhanced {
      AXUIElementSetAttributeValue(owner, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }
  }

  // `local` is dictation started on this Mac, never the phone. Only it may type into
  // microphonia's own text boxes, which go through AppKit: querying our own process over AX
  // from the main thread can stall.
  static func get(local: Bool = false) throws -> Target {
    guard let app = NSWorkspace.shared.frontmostApplication else {
      throw Problem("click in a text field, then try again.")
    }
    let bundle = app.bundleIdentifier ?? ""
    if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
      guard local else { throw Problem("focus a text field outside microphonia on your mac.") }
      guard let view = NSApp.keyWindow?.firstResponder as? NSTextView, view.isEditable,
        !(view.delegate is NSSecureTextField)
      else {
        throw Problem("click in a text box first. to practise, open set up dictation in settings.")
      }
      let range = view.selectedRange()
      return Target(
        field: .own(view), pid: app.processIdentifier,
        selection: CFRange(location: range.location, length: range.length), bundle: bundle)
    }
    guard AXIsProcessTrusted() else {
      throw Problem("accessibility is off. open set up dictation in settings to turn it on.")
    }
    let owner = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(owner, 1.5)
    if terminals.contains(bundle) {
      guard !IsSecureEventInputEnabled() else {
        throw Problem("secure input is on, as at a password prompt. text stays in history.")
      }
      // Output keeps moving a terminal's selection, so only the window is pinned.
      guard let window = value(owner, kAXFocusedWindowAttribute),
        CFGetTypeID(window) == AXUIElementGetTypeID()
      else {
        throw Problem("click in a terminal window, then try again.")
      }
      return Target(
        field: .terminal(window: window as! AXUIElement), pid: app.processIdentifier,
        selection: CFRange(location: 0, length: 0), bundle: bundle)
    }
    var focused = value(owner, kAXFocusedUIElementAttribute)
    if focused == nil {
      prepareEditor(app)
      focused = value(owner, kAXFocusedUIElementAttribute)
    }
    guard let item = focused,
      CFGetTypeID(item) == AXUIElementGetTypeID()
    else {
      throw Problem("no accessible target. text stays in history.")
    }
    var el = item as! AXUIElement
    AXUIElementSetMessagingTimeout(el, 1.5)
    // Rich web editors (e.g. Outlook, Gmail, Mail) sometimes report the caret on a child
    // AXStaticText node inside an editable AXTextArea / AXGroup / AXWebArea.
    if (value(el, kAXRoleAttribute) as? String) == "AXStaticText" {
      var ancestor = el
      for _ in 0..<3 {
        guard let parent = value(ancestor, kAXParentAttribute),
          CFGetTypeID(parent) == AXUIElementGetTypeID()
        else { break }
        ancestor = parent as! AXUIElement
        AXUIElementSetMessagingTimeout(ancestor, 1.5)
        let parentRole = value(ancestor, kAXRoleAttribute) as? String
        if parentRole == "AXTextArea" || parentRole == "AXTextField"
          || parentRole == "AXComboBox" || parentRole == "AXGroup"
          || parentRole == "AXWebArea"
        {
          el = ancestor
          break
        }
      }
    }
    let explicitEditable = value(el, "AXEditable") as? Bool
    let inferredEditable: Bool? =
      explicitEditable
      ?? (isSettable(el, kAXSelectedTextAttribute) || isSettable(el, kAXValueAttribute)
        || value(el, kAXInsertionPointLineNumberAttribute) != nil
        ? true : nil)
    guard let role = value(el, kAXRoleAttribute) as? String,
      let route = EditorInput.route(
        bundle: bundle, role: role, subrole: value(el, kAXSubroleAttribute) as? String,
        protected: value(el, "AXProtectedContent") as? Bool == true,
        editable: inferredEditable, secureInput: IsSecureEventInputEnabled())
    else {
      throw Problem("secure or unsupported field. choose a standard text editor.")
    }
    let window: AXUIElement? = {
      guard let w = value(owner, kAXFocusedWindowAttribute),
        CFGetTypeID(w) == AXUIElementGetTypeID()
      else { return nil }
      return (w as! AXUIElement)
    }()
    var range: CFRange?
    if let selected = value(el, kAXSelectedTextRangeAttribute),
      CFGetTypeID(selected) == AXValueGetTypeID()
    {
      var r = CFRange(location: 0, length: 0)
      if AXValueGetValue(selected as! AXValue, .cfRange, &r),
        r.location >= 0, r.location != NSNotFound, r.length >= 0
      {
        range = r
      }
    }
    if route != .paste, range == nil {
      throw Problem("cannot verify insertion point.")
    }
    return Target(
      field: .other(el, route, window: window), pid: app.processIdentifier, selection: range,
      bundle: bundle)
  }
  private static func value(_ obj: AXUIElement, _ key: String) -> CFTypeRef? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(obj, key as CFString, &v) == .success else { return nil }
    return v
  }
  private static func isSettable(_ obj: AXUIElement, _ key: String) -> Bool {
    var settable = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(obj, key as CFString, &settable) == .success
      && settable.boolValue
  }

  func insert(_ text: String) async throws {
    let changed = Problem("focus or selection changed. text retained.")
    let own = if case .own = field { true } else { false }
    let now = try Target.get(local: own)
    guard now.pid == pid else { throw changed }
    switch (field, now.field) {
    case (.own(let view), .own(let current)) where view === current:
      guard let s1 = selection, let s2 = now.selection,
        s1.location == s2.location, s1.length == s2.length
      else { throw changed }
      view.insertText(text, replacementRange: view.selectedRange())
    case (.other(let element, .keyboard, _), .other(let current, .keyboard, _))
      where CFEqual(element, current):
      guard let s1 = selection, let s2 = now.selection,
        s1.location == s2.location, s1.length == s2.length
      else { throw changed }
      let chunks = terminalChunks(text, limit: 1)
      try type(chunks)
      let sent = String(decoding: chunks.joined(), as: UTF16.self)
      // Posting a key event doesn't tell us whether the editor accepted it.
      // Only re-read; a second write could duplicate a delayed or partial edit.
      for delay in [80, 150, 300] {
        try await Task.sleep(for: .milliseconds(delay))
        guard let latest = try? Target.get(), latest.pid == pid,
          case .other(let focused, .keyboard, _) = latest.field,
          let caret = latest.selection,
          CFEqual(element, focused) else { break }
        if caret.length == 0,
          let value = Self.value(focused, kAXValueAttribute) as? String,
          EditorInput.confirmed(sent, in: value, start: s1.location, caret: caret.location)
        { return }
      }
      throw Problem("couldn’t verify insertion. check the chat before copying.")
    case (.other(let element, .selectedText, _), .other(let current, .selectedText, _))
      where CFEqual(element, current):
      guard let s1 = selection, let s2 = now.selection,
        s1.location == s2.location, s1.length == s2.length
      else { throw changed }
      if AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString)
        == .success
      {
        return
      }
      guard !IsSecureEventInputEnabled() else {
        throw Problem("app rejected insertion. copy from history.")
      }
      try await paste(text)
    case (.other(let element, .paste, let window), .other(let current, .paste, let currentWindow)):
      guard !IsSecureEventInputEnabled() else {
        throw Problem("secure input is on. text stays in history.")
      }
      let sameElement = CFEqual(element, current)
      let sameWindow =
        window != nil && currentWindow != nil && CFEqual(window!, currentWindow!)
      guard sameElement || sameWindow else { throw changed }
      if sameElement, let s1 = selection, let s2 = now.selection,
        s1.location != s2.location || s1.length != s2.length
      {
        throw changed
      }
      try await paste(text)
    case (.terminal(let window), .terminal(let current)) where CFEqual(window, current):
      try type(terminalChunks(text))
    default: throw changed
    }
  }

  // Rich web/Office editors (Outlook, Gmail, Word, Teams, Notion, Slack) often ignore
  // AXSelectedText mutations. Paste via Cmd+V while preserving the user's clipboard.
  private func paste(_ text: String) async throws {
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
      throw Problem("focus or selection changed. text retained.")
    }
    let pb = NSPasteboard.general
    let saved: [[NSPasteboard.PasteboardType: Data]] = (pb.pasteboardItems ?? []).map { item in
      var data = [NSPasteboard.PasteboardType: Data]()
      for type in item.types {
        if let value = item.data(forType: type) { data[type] = value }
      }
      return data
    }
    pb.clearContents()
    guard pb.setString(text, forType: .string) else {
      throw Problem("could not paste into this app. copy from history.")
    }
    pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
    pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))
    let written = pb.changeCount
    let source = CGEventSource(stateID: .combinedSessionState)
    guard let down = CGEvent(
      keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
      let up = CGEvent(
        keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
    else {
      throw Problem("could not paste into this app. copy from history.")
    }
    down.flags = .maskCommand
    up.flags = .maskCommand
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
    try? await Task.sleep(for: .milliseconds(220))
    if pb.changeCount == written {
      pb.clearContents()
      if !saved.isEmpty {
        let restored = saved.map { dict -> NSPasteboardItem in
          let item = NSPasteboardItem()
          for (type, data) in dict { item.setData(data, forType: type) }
          return item
        }
        pb.writeObjects(restored)
      }
    }
  }
  // Web editors may only consume one character from each key event. Neither
  // chat nor terminals should receive Return, even for a multiline transcript.
  private func type(_ chunks: [[UInt16]]) throws {
    let source = CGEventSource(stateID: .privateState)
    for chunk in chunks {
      guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
        let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
      else {
        throw Problem("could not type into this app. copy from history.")
      }
      down.flags = []
      up.flags = []
      down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
      down.postToPid(pid)
      up.postToPid(pid)
    }
  }
}

@MainActor final class Receiver {
  private var listener: NWListener?
  private var pending: (UUID, Target, Date)?
  private var warmup: Task<Void, Never>?
  private var cleanup: (connection: NWConnection, task: Task<String, Error>)?
  func start(_ model: Studio) throws {
    if Key.read() == nil { try rotate() }
    let settings = NWParameters.tcp
    settings.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 8765)
    let server = try NWListener(using: settings)
    listener = server
    server.newConnectionHandler = { [weak self, weak model] conn in
      Task { @MainActor in
        guard let self, let model else {
          conn.cancel()
          return
        }
        conn.stateUpdateHandler = { [weak self, weak conn] state in
          switch state {
          case .cancelled, .failed:
            Task { @MainActor [weak self, weak conn] in
              if let cleanup = self?.cleanup, cleanup.connection === conn { cleanup.task.cancel() }
            }
          default: break
          }
        }
        conn.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { conn.cancel() }
        self.read(conn, Data(), model)
      }
    }
    server.stateUpdateHandler = { [weak model] state in
      if case .failed(let error) = state {
        Task { @MainActor in model?.status = error.localizedDescription }
      }
    }
    server.start(queue: .main)
  }
  func rotate() throws {
    var bytes = [UInt8](repeating: 0, count: 32)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      throw Problem("could not generate pairing key.")
    }
    let token = bytes.map { String(format: "%02x", $0) }.joined()
    try Key.save(token)
    pending = nil
    warmup?.cancel()
    cleanup?.task.cancel()
  }
  private func finishedWarmup() { warmup = nil }
  private func read(_ c: NWConnection, _ previous: Data, _ model: Studio) {
    c.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
      [weak self] data, _, done, error in
      Task { @MainActor in
        guard let self, let data, error == nil, let token = Key.read() else {
          c.cancel()
          return
        }
        let buffer = previous + data
        let status: String
        let reply: Reply
        switch HTTP.parse(buffer, key: token) {
        case .more:
          if done { c.cancel() } else { self.read(c, buffer, model) }
          return
        case .denied:
          status = "403 Forbidden"
          reply = Reply(ok: false, message: "denied.")
        case .complete(let packet):
          status = "200 OK"
          do { reply = try await self.handle(packet, model, c) } catch {
            reply = Reply(ok: false, message: error.localizedDescription)
          }
        }
        let body = (try? JSONEncoder().encode(reply)) ?? Data()
        let header =
          "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data(header.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
      }
    }
  }
  private func handle(_ p: Wire, _ model: Studio, _ connection: NWConnection) async throws -> Reply {
    switch p.action {
    case .ping: return Reply(ok: true, message: "mac paired.")
    case .prepareCleanup, .cleanup:
      let unavailable = Reply(ok: false, message: "cleanup unavailable.", id: p.id)
      guard p.notes == nil, p.baseline == nil, cleanup == nil,
        !model.busy, model.active == nil, model.comparisonID == nil,
        let file = ModelStore.installedPreferredFile
      else { return unavailable }
      if p.action == .prepareCleanup {
        guard p.text == nil, p.style == nil else { return unavailable }
        if warmup == nil {
          warmup = Task.detached(priority: .utility) { [weak self] in
            if !Task.isCancelled { await LocalDecoder.shared.warm(model: file) }
            await self?.finishedWarmup()
          }
        }
        return Reply(ok: true, message: "ready.", id: p.id)
      }
      guard let text = p.text, text.utf8.count <= 16_384, text.count <= 1_600,
        text.contains(where: { !$0.isWhitespace }),
        let style = p.style, style != .verbatim, style != .custom,
        let prompt = OpenWhispr.prompt(text, style: style, library: Library())
      else { return unavailable }

      // Keep the decoder slot until cancellation has actually unwound.
      let deadline = ProcessInfo.processInfo.systemUptime + 4.5
      let task = Task.detached(priority: .userInitiated) {
        try await LocalDecoder.shared.generate(prompt, model: file, deadline: deadline)
      }
      cleanup = (connection, task)
      defer { cleanup = nil }
      guard let result = try? await task.value, !task.isCancelled,
        ProcessInfo.processInfo.systemUptime < deadline, result.utf8.count <= 16_384,
        result.contains(where: { !$0.isWhitespace })
      else { return unavailable }
      return Reply(ok: true, message: "cleaned.", id: p.id, cleaned: result)
    case .sync:
      guard let notes = p.notes, let base = p.baseline else { throw Problem("invalid sync.") }
      model.db.merge(notes, baseline: base)
      try model.persist()
      return Reply(ok: true, message: "notes synced.", notes: model.db.notes)
    case .begin, .insert:
      if model.db.receipts[p.id] != nil { return Reply(ok: true, message: "already inserted.") }
      if p.action == .begin {
        pending = (p.id, try Target.get(), Date())
        return Reply(ok: true, message: "ready.")
      }
      guard let (id, target, time) = pending, id == p.id, Date().timeIntervalSince(time) < 600,
        let text = p.text, !text.isEmpty, text.utf8.count <= 100000
      else {
        throw Problem("target expired. refocus and retry.")
      }
      pending = nil
      try await target.insert(text)
      model.db.receipts[id] = Date()
      try model.persist()
      return Reply(ok: true, message: "inserted.")
    }
  }
}

// Reconnects Tailscale automatically on launch and wake when the user is already
// signed in and Tailscale was simply stopped. Never prompts or alters Tailscale Serve.
enum TailscaleHelper {
  private static let candidates = [
    "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
    "/usr/local/bin/tailscale",
    "/opt/homebrew/bin/tailscale",
  ]

  private struct Status: Decodable {
    let BackendState: String?
    let HaveNodeKey: Bool?
  }

  static func reconnectIfNeeded() {
    Task.detached(priority: .utility) {
      guard let binary = candidates.first(where: { isTrustedBinary($0) }),
        let data = run(binary, arguments: ["status", "--json"]),
        let status = try? JSONDecoder().decode(Status.self, from: data),
        status.BackendState == "Stopped", status.HaveNodeKey == true
      else { return }
      _ = run(binary, arguments: ["up"])
    }
  }

  private static func isTrustedBinary(_ path: String) -> Bool {
    var info = stat()
    guard FileManager.default.isExecutableFile(atPath: path),
      stat(path, &info) == 0,
      (info.st_mode & S_IFMT) == S_IFREG,
      (info.st_mode & (S_IWGRP | S_IWOTH)) == 0
    else { return false }
    return path.hasPrefix("/Applications/Tailscale.app/") || info.st_uid == 0
  }

  private static func run(_ path: String, arguments: [String], timeout: TimeInterval = 6) -> Data? {
    let process = Process()
    let out = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardOutput = out
    process.standardError = FileHandle.nullDevice
    do {
      try process.run()
    } catch {
      return nil
    }
    let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
    timer.schedule(deadline: .now() + timeout)
    timer.setEventHandler { if process.isRunning { process.terminate() } }
    timer.resume()
    defer { timer.cancel() }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? data : nil
  }
}
