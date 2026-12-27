import AppKit
import LocalLLM
import SwiftUI

private final class BarHost<Content: View>: NSHostingView<Content> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor final class BarState: ObservableObject {
  @Published var near = false
  @Published var hovered: BarAction?
  @Published var message = ""
  var layout = BarLayout.resting { didSet { if layout != oldValue { changed() } } }
  var boxHeight = 0.0 { didSet { if boxHeight != oldValue { changed() } } }
  // What the pointer is over depends on both, so they have to be hit tested again.
  var changed: () -> Void = {}
  private var clear: Task<Void, Never>?
  func show(_ text: String) {
    clear?.cancel()
    message = text == "ready." ? "" : text
    clear = Task {
      let seconds: Double = ["inserted.", "stopped.", "copied."].contains(text) ? 1.1 : 3
      try? await Task.sleep(for: .seconds(seconds))
      if !Task.isCancelled { message = "" }
    }
  }
}

@MainActor final class Desktop: NSObject, NSApplicationDelegate {
  private let state = BarState()
  private var proximity = BarProximity()
  private var panel: NSPanel?
  private var timer: Timer?
  func applicationDidFinishLaunching(_ notification: Notification) {
    let bar = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 344, height: 260),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    bar.level = .floating
    bar.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    bar.isOpaque = false
    bar.backgroundColor = .clear
    bar.hasShadow = false
    bar.hidesOnDeactivate = false
    bar.becomesKeyOnlyIfNeeded = true
    bar.ignoresMouseEvents = true
    let host = BarHost(rootView: Pill(state: state).environmentObject(Studio.shared))
    host.sizingOptions = []
    bar.contentView = host
    panel = bar
    update()
    bar.orderFrontRegardless()
    state.changed = { [weak self] in Task { @MainActor in self?.track() } }
    watch(host)
    Target.prepareEditor(NSWorkspace.shared.frontmostApplication)
    Shortcuts.shared.install()
    Studio.shared.playback.prepare()
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(sleeping(_:)),
      name: NSWorkspace.willSleepNotification, object: nil)
  }

  // Follow the pointer and the focused screen from events instead of polling fast.
  private func watch(_ host: NSView) {
    // Global monitors never see events sent to this app, and an inactive app only gets
    // moves over its own panel from a tracking area.
    host.addTrackingArea(
      NSTrackingArea(
        rect: .zero,
        options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
        owner: self))
    let events: NSEvent.EventTypeMask = [
      .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .leftMouseUp,
      .rightMouseUp,
    ]
    let handle = { [weak self] (type: NSEvent.EventType) in
      MainActor.assumeIsolated {
        // A click can move focus to another screen.
        if type == .leftMouseUp || type == .rightMouseUp { self?.update() } else { self?.track() }
      }
    }
    _ = NSEvent.addGlobalMonitorForEvents(matching: events) { handle($0.type) }
    _ = NSEvent.addLocalMonitorForEvents(matching: events) {
      handle($0.type)
      return $0
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(moved(_:)),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(focused(_:)),
      name: NSWindow.didBecomeKeyNotification, object: nil)
    for name in [
      NSWorkspace.activeSpaceDidChangeNotification,
      NSWorkspace.didActivateApplicationNotification,
    ] {
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(moved(_:)), name: name, object: nil)
    }
    // Keyboard focus can change screens without any event or notification.
    let follow = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.update() }
    }
    follow.tolerance = 0.25
    RunLoop.main.add(follow, forMode: .common)
    timer = follow
  }

  @objc private func moved(_ notification: Notification) {
    if notification.name == NSWorkspace.didActivateApplicationNotification {
      Target.prepareEditor(notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
    }
    update()
  }
  // So the local monitor sees the pointer move over this app's own windows too.
  @objc private func focused(_ notification: Notification) {
    (notification.object as? NSWindow)?.acceptsMouseMovedEvents = true
  }
  @objc(mouseEntered:) private func pointerEntered(_ event: NSEvent) { track() }
  @objc(mouseMoved:) private func pointerMoved(_ event: NSEvent) { track() }
  @objc(mouseExited:) private func pointerExited(_ event: NSEvent) { track() }

  private func update() {
    guard let panel, let frame = NSScreen.main?.visibleFrame else { return }
    let origin = CGPoint(x: floor(frame.midX - panel.frame.width / 2), y: frame.minY)
    if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    track()
  }

  private func track() {
    guard let panel else { return }
    let p = NSEvent.mouseLocation
    let x = p.x - panel.frame.midX
    let y = p.y - panel.frame.minY - 10
    let near = proximity.update(x: x, y: y)
    if state.near != near { state.near = near }
    let hovered = state.layout.hit(x: x, y: y)
    if state.hovered != hovered { state.hovered = hovered }
    let pass = hovered == nil && !BarBox.contains(x: x, y: y, height: state.boxHeight)
    if panel.ignoresMouseEvents != pass { panel.ignoresMouseEvents = pass }
  }
  @objc private func sleeping(_ notification: Notification) {
    Shortcuts.shared.resetPress()
    if Studio.shared.active != nil { Studio.shared.cancel() }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
  // llama.cpp aborts if the process exits while the cleanup model is still loaded.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    Task.detached {
      await LocalDecoder.shared.unload()
      // Reply through the run loop: when terminate() came from a main-queue block, a main
      // actor task would never run and quitting would hang.
      CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
        MainActor.assumeIsolated { sender.reply(toApplicationShouldTerminate: true) }
      }
      CFRunLoopWakeUp(CFRunLoopGetMain())
    }
    return .terminateLater
  }
  func applicationWillTerminate(_ notification: Notification) {
    timer?.invalidate()
    Shortcuts.shared.uninstall()
    Studio.shared.save()
    Studio.shared.cancel()
    Studio.shared.playback.flushOnExit()
  }
}

extension BarAction {
  fileprivate var title: String {
    switch self {
    case .dictate: return "dictate."
    case .recordNote: return "dictate a note."
    case .openScratchpad: return "open scratchpad."
    case .cancel: return "cancel recording."
    case .stop: return "finish dictation."
    }
  }

  fileprivate var symbol: String {
    switch self {
    case .dictate: return "mic.fill"
    case .recordNote: return "record.circle"
    case .openScratchpad: return "note.text"
    case .cancel: return "xmark"
    case .stop: return "stop.fill"
    }
  }
}

struct Pill: View {
  @EnvironmentObject var s: Studio
  @ObservedObject var state: BarState
  @ObservedObject private var keys = Shortcuts.shared
  @AppStorage("barScratchpad") private var scratchpad = true
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var messageWidth: CGFloat = 160
  @State private var textHeight: CGFloat = 0
  init(state: BarState) { self.state = state }
  private var listening: Bool { s.active != nil }
  private var layout: BarLayout {
    if listening { return .recording }
    if s.busy || !state.message.isEmpty { return .passive }
    return state.near && s.comparisonID == nil ? .actions(scratchpad: scratchpad) : .resting
  }
  // Hidden while recording; the next finished dictation replaces it.
  private var boxed: String? { listening ? nil : s.missed }

  private var morph: Animation? { reduced ? nil : .spring(duration: 0.23, bounce: 0.08) }

  var body: some View {
    let layout = layout
    let targets = layout.targets
    ZStack(alignment: .bottom) {
      Color.clear.allowsHitTesting(false)
      capsule(layout)
      if let text = boxed {
        box(text)
          .offset(y: -BarBox.bottom)
          .transition(.scale(scale: 0.95, anchor: .bottom).combined(with: .opacity))
      } else if case .actions = layout,
        let target = targets.first(where: { $0.action == state.hovered })
      {
        hint(target.action).offset(x: target.x, y: -38)
      }
      if layout == .recording && !s.playback.warning.isEmpty {
        warning.offset(y: -52).transition(.opacity)
      }
      ForEach(targets, id: \.action) { target in
        button(target)
          .offset(x: target.x, y: target.height / 2 - target.y)
          .transition(.scale(scale: 0.6).combined(with: .opacity))
      }
    }
    .font(.system(size: 13, weight: .semibold))
    .foregroundStyle(.white).lineLimit(1).buttonStyle(.plain)
    .animation(morph, value: layout)
    .animation(morph, value: messageWidth)
    .animation(morph, value: s.capturing)
    .animation(morph, value: boxed)
    .padding(.bottom, 10)
    .onChange(of: layout, initial: true) { _, value in state.layout = value }
    .onChange(of: boxed == nil) { _, hidden in if hidden { state.boxHeight = 0 } }
    .onChange(of: listening) { _, active in
      if !active && !s.playback.warning.isEmpty { state.show(s.playback.warning) }
    }
    .onChange(of: s.busy) { _, busy in
      if !busy && !listening { state.show(s.status) }
    }
    .onChange(of: s.status) { _, status in
      if !listening && !s.busy { state.show(status) }
    }
  }

  private func box(_ text: String) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("not inserted.")
        Spacer()
        Button {
          s.dismissMissed()
        } label: {
          Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
            .frame(width: 24, height: 24).background(.white.opacity(0.13), in: Circle())
            .contentShape(Circle())
        }
        .accessibilityLabel("dismiss.")
      }
      ScrollView {
        Text(text).font(.system(size: 13)).lineLimit(nil)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            textHeight = $0
          }
      }
      .frame(height: min(textHeight, 96))
      .scrollBounceBehavior(.basedOnSize)
      HStack {
        Spacer()
        Button {
          s.copyMissed()
        } label: {
          Label("copy.", systemImage: "doc.on.doc").foregroundStyle(.black)
            .padding(.horizontal, 14).frame(height: 28)
            .background(.white, in: Capsule()).contentShape(Capsule())
        }
      }
    }
    .padding(12)
    .frame(width: BarBox.width)
    .background(Color(white: 0.045), in: RoundedRectangle(cornerRadius: 16))
    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.3), lineWidth: 1))
    .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.height
    } action: {
      state.boxHeight = $0
    }
  }

  private func surface(_ action: BarAction) -> Color {
    switch action {
    case .stop: return .white
    case .cancel: return .white.opacity(state.hovered == action ? 0.24 : 0.13)
    default: return Color(white: state.hovered == action ? 0.14 : 0.035)
    }
  }

  private func button(_ target: BarTarget) -> some View {
    let action = target.action
    return Button {
      perform(action)
    } label: {
      Image(systemName: action.symbol)
        .font(.system(size: action == .recordNote ? 17 : 14, weight: .medium))
        .foregroundStyle(action == .stop ? Color.black : .white)
        .frame(width: target.width, height: target.height)
      .background {
        if action != .dictate {
          Capsule().fill(surface(action))
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
            .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
        }
      }
      .contentShape(Capsule())
    }
    .accessibilityLabel(action == .dictate ? "dictate at cursor." : action.title)
  }

  private func perform(_ action: BarAction) {
    switch action {
    case .dictate, .recordNote:
      Task {
        guard s.active == nil, !s.busy else { return }
        await s.toggle(action == .dictate ? .cursor : .note)
      }
    case .openScratchpad:
      guard s.active == nil, !s.busy, scratchpad else { return }
      s.showScratchpad()
    case .cancel:
      if listening { s.cancel() }
    case .stop:
      guard let mode = s.active else { return }
      let start = s.started
      Task {
        guard s.active == mode, s.started == start else { return }
        await s.toggle(mode)
      }
    }
  }

  private func hintKey(_ action: BarAction) -> String? {
    if action == .openScratchpad { return keys.scratchpad?.name }
    guard action == .dictate else { return nil }
    return keys.dictationHint
  }
  private func hint(_ action: BarAction) -> some View {
    HStack(spacing: 7) {
      Text(action.title)
      if let key = hintKey(action) {
        Text(key).font(.system(size: 11, weight: .medium))
          .padding(.horizontal, 5).padding(.vertical, 2)
          .background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
      }
    }
    .bubble()
    .accessibilityHidden(true)
  }

  private var warning: some View {
    HStack(spacing: 7) {
      Image(systemName: "speaker.wave.2.fill")
      Text(s.playback.warning).font(.system(size: 11, weight: .medium))
    }
    .bubble()
    .accessibilityElement(children: .combine)
  }

  // One surface for every layout, so the bar morphs instead of swapping shapes. It is the
  // resting dash, then the microphone button, then the recording and message pill.
  private func capsule(_ layout: BarLayout) -> some View {
    let x: Double
    let width: Double
    let height: Double
    let fill: Color
    let stroke: Color
    switch layout {
    case .resting:
      (x, width, height) = (0, 40, 8)
      (fill, stroke) = (Color(white: 0.08).opacity(0.72), .white.opacity(0.45))
    case .actions:
      let mic = layout.targets[0]
      (x, width, height) = (mic.x, mic.width, mic.height)
      (fill, stroke) = (surface(.dictate), .white.opacity(0.18))
    case .recording, .passive:
      (x, width, height) = (0, layout == .passive ? messageWidth : 228, 44)
      fill = Color(white: 0.045)
      stroke = .white.opacity(s.capturing ? 0.65 : 0.3)
    }
    return ZStack {
      switch layout {
      case .resting, .actions: EmptyView()
      case .recording: recording.transition(.opacity)
      case .passive: passive.transition(.opacity)
      }
    }
    .frame(width: width, height: height)
    .background(fill, in: Capsule())
    .clipShape(Capsule())
    .overlay(Capsule().strokeBorder(stroke, lineWidth: 1))
    .shadow(color: .black.opacity(0.24), radius: 4, y: 1)
    .offset(x: x)
    .allowsHitTesting(false)
  }

  private var recording: some View {
    HStack(spacing: 8) {
      // Dimmed, with a still clock, until the mic is actually open.
      Meter(level: s.micLevel, bars: 13, amplitude: 23).opacity(s.capturing ? 1 : 0.35)
      Group {
        if s.capturing { Text(s.started, style: .timer) } else { Text("0:00") }
      }.monospacedDigit().fixedSize()
    }
    .frame(width: 228, height: 44)
  }

  private var passive: some View {
    HStack(spacing: 8) {
      if s.busy {
        // The bar is always dark, so ask for the light spinner.
        ProgressView().controlSize(.small).tint(.white).environment(\.colorScheme, .dark)
        Text(s.status)
      } else {
        Image(
          systemName: state.message == "inserted." || state.message.hasPrefix("saved")
            ? "checkmark.circle.fill" : "info.circle")
        Text(state.message).truncationMode(.tail)
      }
    }
    .padding(.horizontal, 16)
    .frame(height: 44)
    .frame(maxWidth: 312)
    .fixedSize(horizontal: true, vertical: false)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      messageWidth = $0
    }
  }
}

extension View {
  // The small black pill above the bar, for hints and warnings.
  fileprivate func bubble() -> some View {
    padding(.horizontal, 12).frame(height: 30)
      .background(.black, in: Capsule())
      .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
      .allowsHitTesting(false)
  }
}
