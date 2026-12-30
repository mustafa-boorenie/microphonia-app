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
  // What the pointer is over depends on the layout, so hit test again on changes.
  var changed: () -> Void = {}
  private var clear: Task<Void, Never>?
  func show(_ text: String) {
    clear?.cancel()
    message = text == "ready." ? "" : text
    clear = Task {
      let seconds: Double = ["inserted.", "stopped.", "copied.", "copied to clipboard."].contains(text) ? 1.4 : 3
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
      contentRect: NSRect(x: 0, y: 0, width: 320, height: 110),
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
    TailscaleHelper.reconnectIfNeeded()
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(sleeping(_:)),
      name: NSWorkspace.willSleepNotification, object: nil)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(woke(_:)),
      name: NSWorkspace.didWakeNotification, object: nil)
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
    let y = p.y - panel.frame.minY - 8
    let near = proximity.update(x: x, y: y)
    if state.near != near { state.near = near }
    let hovered = state.layout.hit(x: x, y: y)
    if state.hovered != hovered { state.hovered = hovered }
    let pass = hovered == nil
    if panel.ignoresMouseEvents != pass { panel.ignoresMouseEvents = pass }
  }
  @objc private func sleeping(_ notification: Notification) {
    Shortcuts.shared.resetPress()
    if Studio.shared.active != nil { Studio.shared.cancel() }
  }
  @objc private func woke(_ notification: Notification) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
      TailscaleHelper.reconnectIfNeeded()
      Studio.shared.resetMicAfterWake()
    }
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

struct Pill: View {
  @EnvironmentObject var s: Studio
  @ObservedObject var state: BarState
  @ObservedObject private var keys = Shortcuts.shared
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var messageWidth: CGFloat = 120
  init(state: BarState) { self.state = state }
  private var listening: Bool { s.active != nil }
  private var layout: BarLayout {
    if listening { return .recording }
    if s.busy || !state.message.isEmpty { return .passive }
    return state.near && s.comparisonID == nil ? .hover : .resting
  }

  private var morph: Animation? { reduced ? nil : .spring(duration: 0.24, bounce: 0.14) }

  var body: some View {
    let layout = layout
    ZStack(alignment: .bottom) {
      Color.clear.allowsHitTesting(false)
      capsule(layout)
      if layout == .hover {
        hoverPrompt
          .offset(y: -22)
          .transition(.scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
      }
      if layout == .recording && !s.playback.warning.isEmpty {
        warning.offset(y: -36).transition(.opacity)
      }
      if let target = layout.targets.first {
        Button {
          Task {
            guard s.active == nil, !s.busy else { return }
            await s.toggle(.cursor)
          }
        } label: {
          Color.clear.frame(width: target.width, height: target.height).contentShape(Capsule())
        }
        .offset(x: target.x, y: target.height / 2 - target.y)
        .accessibilityLabel("dictate.")
      }
    }
    .font(.system(size: 12, weight: .medium))
    .foregroundStyle(.white).lineLimit(1).buttonStyle(.plain)
    .animation(morph, value: layout)
    .animation(morph, value: messageWidth)
    .animation(morph, value: s.capturing)
    .padding(.bottom, 8)
    .onChange(of: layout, initial: true) { _, value in state.layout = value }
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

  private var hoverPrompt: some View {
    VStack(spacing: 2) {
      HStack(spacing: 6) {
        Text("dictate")
        Text(keys.dictationHint)
          .font(.system(size: 10.5, weight: .semibold))
          .padding(.horizontal, 5).padding(.vertical, 1.5)
          .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
      }
      Text("copies to clipboard if no text field is active")
        .font(.system(size: 10.5))
        .foregroundStyle(.white.opacity(0.68))
    }
    .padding(.horizontal, 12).padding(.vertical, 7)
    .background(Color(white: 0.05).opacity(0.95), in: RoundedRectangle(cornerRadius: 11))
    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.18), lineWidth: 0.75))
    .shadow(color: .black.opacity(0.28), radius: 6, y: 2)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private var warning: some View {
    HStack(spacing: 6) {
      Image(systemName: "speaker.wave.2.fill").font(.system(size: 10))
      Text(s.playback.warning).font(.system(size: 11, weight: .medium))
    }
    .bubble()
    .accessibilityElement(children: .combine)
  }

  // One sleek surface for every state so the pill morphs smoothly.
  private func capsule(_ layout: BarLayout) -> some View {
    let width: Double
    let height: Double
    let fill: Color
    let stroke: Color
    switch layout {
    case .resting:
      (width, height) = (38, 6)
      (fill, stroke) = (Color(white: 0.08).opacity(0.68), .white.opacity(0.38))
    case .hover:
      (width, height) = (52, 12)
      (fill, stroke) = (Color(white: 0.1).opacity(0.92), .white.opacity(0.35))
    case .recording:
      (width, height) = (92, 28)
      fill = Color(white: 0.045)
      stroke = .white.opacity(s.capturing ? 0.58 : 0.28)
    case .passive:
      (width, height) = (max(92, messageWidth), 28)
      fill = Color(white: 0.045)
      stroke = .white.opacity(0.28)
    }
    return ZStack {
      switch layout {
      case .resting, .hover: EmptyView()
      case .recording: recording.transition(.opacity)
      case .passive: passive.transition(.opacity)
      }
    }
    .frame(width: width, height: height)
    .background(fill, in: Capsule())
    .clipShape(Capsule())
    .overlay(Capsule().strokeBorder(stroke, lineWidth: 0.75))
    .shadow(color: .black.opacity(0.24), radius: 4, y: 1)
    .allowsHitTesting(false)
  }

  private var recording: some View {
    Meter(level: s.micLevel, bars: 11, amplitude: 14)
      .foregroundStyle(.white)
      .opacity(s.capturing ? 1 : 0.4)
      .frame(width: 92, height: 28)
  }

  private var passive: some View {
    HStack(spacing: 6) {
      if s.busy {
        ProgressView().controlSize(.mini).tint(.white).environment(\.colorScheme, .dark)
        Text(s.status)
      } else {
        Image(
          systemName: state.message == "inserted." || state.message.hasPrefix("copied")
            || state.message.hasPrefix("saved")
            ? "checkmark.circle.fill" : "info.circle"
        ).font(.system(size: 11))
        Text(state.message).truncationMode(.tail)
      }
    }
    .padding(.horizontal, 12)
    .frame(height: 28)
    .frame(maxWidth: 260)
    .fixedSize(horizontal: true, vertical: false)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      messageWidth = $0
    }
  }
}

extension View {
  // The small black pill above the bar for warnings.
  fileprivate func bubble() -> some View {
    padding(.horizontal, 10).frame(height: 26)
      .background(.black, in: Capsule())
      .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
      .allowsHitTesting(false)
  }
}
