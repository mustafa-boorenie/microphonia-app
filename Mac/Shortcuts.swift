import AppKit
import Carbon.HIToolbox
import SwiftUI

extension TalkKey {
  static let toggle = TalkKey(
    kind: .key, code: 49, flags: UInt32(controlKey | optionKey), label: "⌃⌥Space")
  static let hold = TalkKey(
    kind: .key, code: 49, flags: UInt32(controlKey | optionKey | shiftKey), label: "⌃⌥⇧Space")
  static let scratchpad = TalkKey(
    kind: .key, code: 45, flags: UInt32(controlKey | optionKey), label: "⌃⌥N")
  static let modifiers: [UInt16: (NSEvent.ModifierFlags, String)] = [
    63: (.function, "fn"), 61: (.option, "Right ⌥"), 62: (.control, "Right ⌃"),
    54: (.command, "Right ⌘"), 60: (.shift, "Right ⇧"), 56: (.shift, "Left ⇧"),
    55: (.command, "Left ⌘"), 58: (.option, "Left ⌥"), 59: (.control, "Left ⌃"),
  ]
  static func chord(_ e: NSEvent) -> TalkKey? {
    var flags: UInt32 = 0
    var label = ""
    let modifiers: [(NSEvent.ModifierFlags, Int, String)] = [
      (NSEvent.ModifierFlags.control, Int(controlKey), "⌃"),
      (.option, Int(optionKey), "⌥"), (.shift, Int(shiftKey), "⇧"), (.command, Int(cmdKey), "⌘"),
    ]
    for (mask, bit, name) in modifiers {
      if e.modifierFlags.contains(mask) {
        flags |= UInt32(bit)
        label += name
      }
    }
    let functionKeys: [UInt16] = [
      122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
    ]
    let names: [UInt16: String] = [
      49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 123: "←", 124: "→", 125: "↓", 126: "↑",
    ]
    if let index = functionKeys.firstIndex(of: e.keyCode) {
      label += "F\(index + 1)"
    } else {
      guard !e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return nil }
      label += names[e.keyCode] ?? e.charactersIgnoringModifiers?.uppercased() ?? "Key \(e.keyCode)"
    }
    return TalkKey(kind: .key, code: UInt32(e.keyCode), flags: flags, label: label)
  }
}

@MainActor final class Shortcuts: ObservableObject {
  static let shared = Shortcuts()
  typealias Action = TalkBindings.Action
  @Published private var bindings = TalkBindings(
    toggle: .toggle, hold: .hold, scratchpad: .scratchpad)
  var toggle: TalkKey { bindings.toggle }
  var hold: TalkKey { bindings.hold }
  var dictationHint: String { bindings.barHint(defaultHold: .hold) }
  var scratchpad: TalkKey? { bindings.scratchpad }
  var sendsInputToCurrentApp: Bool { bindings.entries.contains { $0.1.kind != .key } }
  @Published private(set) var editing: Action?
  @Published private(set) var swapOffer: Action?
  func dismissSwap() { swapOffer = nil }
  @Published private(set) var check = ShortcutCheck()
  var testing: Bool { check != .inactive }
  func test(_ enabled: Bool) {
    guard editing == nil else { return }
    resetPress()
    dismissSwap()
    check = enabled ? .waiting : .inactive
  }
  @Published private(set) var error = ""
  private var refs = [Action: EventHotKeyRef]()
  private var handler: EventHandlerRef?
  private var monitors = [Any]()
  private var trust: NSObjectProtocol?
  private var modifier: UInt16?
  private var press = TalkPress()
  private var tapExpiry: Task<Void, Error>?
  private var pressed = Set<Action>()
  private let signature: UInt32 = 0x4D50_484E

  func install() {
    func saved(_ action: Action) -> TalkKey? {
      guard let data = UserDefaults.standard.data(forKey: "talkKey\(action.rawValue)") else {
        return nil
      }
      return try? JSONDecoder().decode(TalkKey.self, from: data)
    }
    bindings = TalkBindings(
      toggle: saved(.toggle) ?? .toggle, hold: saved(.hold) ?? .hold,
      scratchpad: saved(.scratchpad) ?? .scratchpad)
    var specs = [
      EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
      EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
    ]
    let result = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        guard let event else { return OSStatus(eventNotHandledErr) }
        var token = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, numericCast(MemoryLayout<EventHotKeyID>.size), nil, &token) == noErr,
          token.signature == 0x4D50_484E, let action = Action(rawValue: token.id)
        else {
          return OSStatus(eventNotHandledErr)
        }
        let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
        let time = GetEventTime(event)
        DispatchQueue.main.async { Shortcuts.shared.perform(action, down, at: time) }
        return noErr
      }, 2, &specs, nil, &handler)
    if result != noErr { error = "keyboard shortcut service unavailable." }
    register()
    watch()
    // Key monitors installed before Accessibility is allowed can stay silent.
    trust = DistributedNotificationCenter.default().addObserver(
      forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
    ) { _ in
      // The new grant is readable shortly after the notification.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Shortcuts.shared.watch() }
    }
  }

  private func unwatch() {
    for monitor in monitors { NSEvent.removeMonitor(monitor) }
    monitors.removeAll()
  }
  private func watch() {
    unwatch()
    resetPress()
    let mask: NSEvent.EventTypeMask = [.flagsChanged, .otherMouseDown, .otherMouseUp]
    if let global = NSEvent.addGlobalMonitorForEvents(
      matching: [mask, .keyDown],
      handler: { [weak self] e in
        if e.type == .keyDown {
          if e.keyCode == 53, Studio.shared.active != nil { Studio.shared.cancel() }
          return
        }
        self?.observe(e)
      })
    {
      monitors.append(global)
    }
    if let local = NSEvent.addLocalMonitorForEvents(
      matching: [mask, .keyDown, .leftMouseDown],
      handler: { [weak self] e in
        guard let self else { return e }
        if self.editing != nil { return self.capture(e) ? nil : e }
        if self.swapOffer != nil && e.type == .keyDown && e.keyCode == 53 {
          self.dismissSwap()
          return nil
        }
        if self.testing && e.type == .keyDown && e.keyCode == 53 {
          self.test(false)
          return nil
        }
        if e.type == .keyDown && e.keyCode == 53 && Studio.shared.active != nil {
          Studio.shared.cancel()
          return nil
        }
        if e.type != .keyDown && e.type != .leftMouseDown { self.observe(e) }
        return e
      })
    {
      monitors.append(local)
    }
  }

  private func unregister() {
    for ref in refs.values { UnregisterEventHotKey(ref) }
    refs.removeAll()
  }
  func uninstall() {
    unregister()
    if let handler { RemoveEventHandler(handler) }
    if let trust { DistributedNotificationCenter.default().removeObserver(trust) }
    unwatch()
  }
  private func register() {
    unregister()
    guard handler != nil else {
      error = "keyboard shortcut service unavailable."
      return
    }
    for (action, key) in bindings.entries where key.kind == .key {
      var ref: EventHotKeyRef?
      let token = EventHotKeyID(signature: signature, id: action.rawValue)
      if RegisterEventHotKey(key.code, key.flags, token, GetApplicationEventTarget(), 0, &ref)
        == noErr,
        let ref
      {
        refs[action] = ref
      } else {
        error = "\(key.name) is unavailable. choose a different shortcut."
      }
    }
  }
  func edit(_ action: Action?) {
    dismissSwap()
    check = .inactive
    resetPress()
    modifier = nil
    editing = action
    error = ""
    if action == nil { register() } else { unregister() }
  }
  func reset() {
    apply(TalkBindings(toggle: .toggle, hold: .hold, scratchpad: .scratchpad))
  }
  func use(_ preset: TalkBindings.Preset) {
    guard let candidate = bindings.preset(preset) else {
      error = "right ⌥ opens scratchpad. change its shortcut first."
      return
    }
    apply(candidate)
  }
  private func apply(_ candidate: TalkBindings) {
    let old = bindings
    let previous = Dictionary(uniqueKeysWithValues: old.entries)
    bindings = candidate
    edit(nil)
    if let (_, key) = candidate.entries.first(where: { action, key in
      key.kind == .key && previous[action] != key && refs[action] == nil
    }) {
      bindings = old
      register()
      error = "\(key.name) is unavailable. your shortcuts haven’t changed."
    } else {
      save()
    }
  }
  private func save() {
    for (action, key) in bindings.entries {
      UserDefaults.standard.set(try? JSONEncoder().encode(key), forKey: "talkKey\(action.rawValue)")
    }
  }
  private func capture(_ event: NSEvent) -> Bool {
    guard let editing else { return false }
    let selected: TalkKey
    switch event.type {
    case .leftMouseDown:
      edit(nil)
      return false
    case .otherMouseDown:
      selected = TalkKey(
        kind: .mouse, code: UInt32(event.buttonNumber), flags: 0,
        label: "Mouse \(event.buttonNumber + 1)")
    case .flagsChanged:
      guard let (mask, label) = TalkKey.modifiers[event.keyCode] else {
        error = "that key can’t be used by itself. try right ⌥, fn or a combination."
        return true
      }
      if event.modifierFlags.contains(mask) {
        modifier = event.keyCode
        return true
      }
      guard modifier == event.keyCode else { return true }
      selected = TalkKey(kind: .modifier, code: UInt32(event.keyCode), flags: 0, label: label)
    case .keyDown:
      modifier = nil
      if event.keyCode == 53 {
        edit(nil)
        return true
      }
      guard let chord = TalkKey.chord(event) else {
        error = "use control, option or command with a typing key."
        return true
      }
      selected = chord
    default: return false
    }
    var candidate = bindings
    guard candidate.assign(selected, to: editing) else {
      if let owner = bindings.swapOffer(for: selected, editing: editing) {
        edit(nil)
        swapOffer = owner
      } else {
        error = "another action uses that shortcut. try a different one."
      }
      return true
    }
    apply(candidate)
    return true
  }
  private func observe(_ event: NSEvent) {
    guard editing == nil else { return }
    for (action, key) in bindings.entries {
      if event.type == .flagsChanged {
        guard key.kind == .modifier, key.code == UInt32(event.keyCode),
          let (mask, _) = TalkKey.modifiers[event.keyCode]
        else { continue }
        perform(action, event.modifierFlags.contains(mask), at: event.timestamp)
      } else if key.kind == .mouse && key.code == UInt32(event.buttonNumber) {
        perform(action, event.type == .otherMouseDown, at: event.timestamp)
      }
    }
  }
  private func cancelTapExpiry() {
    tapExpiry?.cancel()
    tapExpiry = nil
  }
  private func cancelHold() {
    cancelTapExpiry()
    press.cancel()
  }
  func resetPress() {
    cancelHold()
    pressed.removeAll()
  }
  private func perform(_ action: Action, _ down: Bool, at time: TimeInterval) {
    guard TalkBindings.canDispatch(editing: editing, pendingSwap: swapOffer) else { return }
    if testing && check.consume(action, down: down) { return }
    let s = Studio.shared
    if action != .hold {
      guard down else {
        pressed.remove(action)
        return
      }
      guard pressed.insert(action).inserted, !s.busy else { return }
      if action == .scratchpad {
        if s.active == nil { s.showScratchpad() }
        return
      }
      cancelHold()
      Task { await s.toggle(.cursor) }
    } else {
      switch down ? press.down(idle: !s.busy && s.active == nil, at: time) : press.up(at: time) {
      case .start:
        Task {
          guard press.engaged, s.active == nil else { return }
          await s.toggle(.cursor)
          if s.active != .cursor { cancelHold() }
        }
      case .stop:
        guard s.active == .cursor else { return }
        Task { if s.active == .cursor { await s.toggle(.cursor) } }
      case .wait:
        // Measure the press by event time, but give queued input a full window after delivery.
        let delay = TalkPress.window + 0.02
        tapExpiry = Task {
          try await Task.sleep(for: .seconds(delay))
          try Task.checkCancellation()
          tapExpiry = nil
          if press.expire(at: time + delay), s.active == .cursor {
            s.cancel(quietly: true)
          }
        }
      case .latch: cancelTapExpiry()
      case .none: break
      }
    }
  }
}

private struct ShortcutChip: View {
  let key: TalkKey?
  var body: some View {
    // Key caps carry no full stop: it would read as part of the shortcut.
    Text(key?.name ?? "unassigned.")
      .font(.system(size: 12, weight: .medium, design: .rounded))
      .lineLimit(1).padding(.horizontal, 9).frame(height: 25)
      .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.13)))
  }
}

struct ShortcutCapture: ViewModifier {
  @ObservedObject private var keys = Shortcuts.shared
  @EnvironmentObject private var studio: Studio

  private func cancel() {
    if keys.editing != nil { keys.edit(nil) }
    if keys.testing { keys.test(false) }
    if keys.swapOffer != nil { keys.dismissSwap() }
  }

  func body(content: Content) -> some View {
    let busy = studio.active != nil || studio.busy
    content
      .disabled(busy)
      .onChange(of: busy) { _, value in if value { cancel() } }
      .onDisappear { cancel() }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
      ) {
        _ in cancel()
      }
  }
}

struct ScratchpadShortcutButton: View {
  @ObservedObject private var keys = Shortcuts.shared
  @State private var showError = false

  var body: some View {
    HStack {
      if keys.editing == .scratchpad {
        Button("press shortcut…", systemImage: "xmark.circle") { keys.edit(nil) }
          .accessibilityLabel("cancel changing the scratchpad shortcut.")
          .help("press a shortcut, or click to cancel.")
      } else {
        Button {
          keys.edit(.scratchpad)
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "keyboard").foregroundStyle(.secondary)
            ShortcutChip(key: keys.scratchpad)
          }
        }
        .accessibilityLabel("change scratchpad shortcut.")
        .accessibilityValue(keys.scratchpad?.name ?? "unassigned.")
        .help("change the shortcut for opening scratchpad.")
      }
    }
    .buttonStyle(.plain)
    .modifier(ShortcutCapture())
    .onChange(of: keys.error) { _, value in showError = !value.isEmpty }
    .popover(isPresented: $showError) { Text(keys.error).padding().frame(maxWidth: 240) }
  }
}

struct ShortcutRow: View {
  let action: Shortcuts.Action
  @ObservedObject private var keys = Shortcuts.shared

  var body: some View {
    let (title, detail, key): (String, String, TalkKey?) =
      switch action {
      case .toggle:
        (action.title, "press once to dictate at the cursor and again to finish.", keys.toggle)
      case .hold:
        (action.title, "hold to talk, or double-tap to keep recording and press again.", keys.hold)
      case .scratchpad:
        (action.title, "bring your notes to the front from any app.", keys.scratchpad)
      }
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        Text(title + ".").fontWeight(.medium)
        Text(detail).font(.caption).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 4)
      if keys.editing == action {
        Text("press a shortcut…").foregroundStyle(.secondary)
        Button("cancel.") { keys.edit(nil) }
      } else {
        ShortcutChip(key: key)
        Button {
          keys.edit(action)
        } label: {
          Text("change.").fontWeight(.medium).frame(minWidth: 64)
        }.buttonStyle(.bordered).controlSize(.large)
          .accessibilityLabel("change \(title) shortcut.").disabled(keys.testing)
      }
    }
    .padding(.vertical, 3)
  }
}

extension TalkBindings.Action {
  fileprivate var title: String {
    switch self {
    case .toggle: return "toggle dictation"
    case .hold: return "hold to talk"
    case .scratchpad: return "open scratchpad"
    }
  }
}

/// Capture prompt, errors and the swap offer that follow a `ShortcutRow`.
struct ShortcutFeedback: View {
  @ObservedObject private var keys = Shortcuts.shared

  var body: some View {
    if keys.editing != nil {
      Label(
        "for right option, press and release the right ⌥ key by itself. press esc to cancel.",
        systemImage: "keyboard"
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    if !keys.error.isEmpty {
      Label(keys.error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
    }
    if let owner = keys.swapOffer {
      VStack(alignment: .leading, spacing: 8) {
        Label(
          owner == .toggle
            ? "use \(keys.toggle.name) to hold and \(keys.hold.name) to toggle?"
            : "use \(keys.hold.name) to toggle and \(keys.toggle.name) to hold?",
          systemImage: "arrow.left.arrow.right"
        ).font(.callout).fixedSize(horizontal: false, vertical: true)
        HStack {
          Button("swap shortcuts.") { keys.use(.swap) }.buttonStyle(.borderedProminent)
          Button("keep current shortcuts.") { keys.dismissSwap() }.buttonStyle(.bordered)
        }
      }.padding(.vertical, 4)
    }
  }
}

struct DesktopPreferences: View {
  @ObservedObject private var keys = Shortcuts.shared
  @AppStorage("quietOutput") private var quiet = true
  @AppStorage("pausePlayers") private var pause = true
  @EnvironmentObject private var studio: Studio

  var body: some View {
    Section("keyboard shortcuts.") {
      Button("set up dictation…", systemImage: "checklist") { studio.showSetup() }
      ShortcutRow(action: .toggle)
      ShortcutRow(action: .hold)
      ShortcutRow(action: .scratchpad)
      ShortcutFeedback()
      if keys.swapOffer == nil && keys.editing == nil {
        if keys.testing {
          HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
              checkStatus
              Text("testing a shortcut won’t record audio or insert text.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(
                  horizontal: false, vertical: true)
            }
            Spacer()
            Button("done.") { keys.test(false) }.buttonStyle(.borderedProminent)
          }
        } else {
          HStack {
            Button("test shortcuts.", systemImage: "keyboard") { keys.test(true) }
            Spacer()
            Menu("quick setup.") {
              if keys.hold == .rightOption {
                Button("swap keys · press right ⌥ to toggle.") { keys.use(.toggleRightOption) }
              } else if keys.toggle == .rightOption {
                Button("swap keys · hold right ⌥ to talk.") { keys.use(.holdRightOption) }
              } else {
                Button("hold right ⌥ to talk.") { keys.use(.holdRightOption) }
                Button("press right ⌥ to toggle.") { keys.use(.toggleRightOption) }
                Button("swap hold and toggle keys.") { keys.use(.swap) }
              }
              Divider()
              Button("reset shortcuts.") { keys.reset() }
            }.fixedSize()
          }
          Text("choose a key combination, f-key, single modifier or extra mouse button.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
      }
      if keys.sendsInputToCurrentApp {
        Text(
          "single modifiers and mouse buttons also reach the current app. avoid keys you use for other shortcuts."
        )
        .font(.caption).foregroundStyle(.secondary)
      }
    }
    .modifier(ShortcutCapture())

    Section("audio while recording.") {
      Toggle("silence mac output.", isOn: $quiet)
      Toggle("pause what’s playing.", isOn: $pause)
      Text(
        "videos and music pause while you dictate and resume afterwards. silencing mutes other sounds on outputs that support it."
      )
      .font(.caption).foregroundStyle(.secondary)
    }
    .disabled(studio.active != nil || studio.busy)
  }

  @ViewBuilder private var checkStatus: some View {
    switch keys.check {
    case .waiting: Label("try a shortcut.", systemImage: "keyboard")
    case .pressed(let action):
      Label("release to check \(action.title).", systemImage: "hand.tap")
    case .verified(let action):
      Label(action.title + " works.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
    case .inactive: EmptyView()
    }
  }
}
