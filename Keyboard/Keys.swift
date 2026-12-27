import UIKit

enum Palette {
  static func gray(_ light: CGFloat, _ dark: CGFloat) -> UIColor {
    UIColor { UIColor(white: $0.userInterfaceStyle == .dark ? dark : light, alpha: 1) }
  }
  static let ink = gray(0, 1)
  static let paper = gray(1, 0)
  static let character = gray(1, 0.42)
  static let function = gray(0.72, 0.27)
  static let pressed = gray(0.84, 0.55)
}

@MainActor protocol KeysDelegate: AnyObject {
  func type(_ text: String, holdingShift: Bool)
  func swipe(_ path: [CGPoint], holdingShift: Bool) -> Bool
  func space()
  func enter()
  func deleteBackward()
  func deleteWord()
  func moveCursor(_ characters: Int)
  func shiftDown(at time: TimeInterval)
  func shiftUp(typed: Bool)
  func show(_ plane: Typing.Plane)
}

private final class CapView: UIView {
  let cap: Typing.Cap
  let label = UILabel()
  let icon = UIImageView()
  init(_ cap: Typing.Cap) {
    self.cap = cap
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    layer.cornerRadius = 8
    layer.cornerCurve = .continuous
    layer.shadowColor = UIColor.black.cgColor
    layer.shadowOffset = CGSize(width: 0, height: 1)
    layer.shadowOpacity = 0.3
    layer.shadowRadius = 0
    label.textAlignment = .center
    label.textColor = Palette.ink
    label.adjustsFontSizeToFitWidth = true
    icon.contentMode = .center
    icon.tintColor = Palette.ink
    addSubview(label)
    addSubview(icon)
    isAccessibilityElement = true
    accessibilityTraits = .keyboardKey
  }
  required init?(coder: NSCoder) { nil }
  override func layoutSubviews() {
    super.layoutSubviews()
    label.frame = bounds.insetBy(dx: 2, dy: 0)
    icon.frame = bounds
    layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 8).cgPath
  }
  func symbol(_ name: String?) {
    icon.image = name.flatMap {
      UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18))
    }
    label.isHidden = name != nil
  }
}

// One view takes every touch, so the gaps between keys are never dead and a second finger can
// start the next letter before the first has lifted.
final class KeysView: UIView {
  weak var delegate: KeysDelegate?
  // Only the globe is a control of its own: the system needs its touch events.
  let globe = UIButton(type: .custom)
  var enabled = true {
    didSet {
      guard enabled != oldValue else { return }
      if !enabled { cancelTouches() }
      for view in caps { view.alpha = enabled || view.cap.key == .globe ? 1 : 0.35 }
    }
  }

  private var plane = Typing.Plane.letters
  private var field = Typing.Field.text
  private var showsGlobe = false
  private var shift = Typing.Shift.State.off
  private var returnTitle: String?
  private var returnEnabled = true
  private var rows: [[CapView]] = []
  private var caps: [CapView] { rows.flatMap { $0 } }

  private struct Track {
    let start: Typing.Key
    let plane: Typing.Plane
    var cap: CapView?
    var committed = false
    var cursorX: CGFloat?
    var typed = false
  }
  private var tracks: [UITouch: Track] = [:]
  private var repeater: Timer?
  private var repeats = 0
  private var holding: Timer?
  private let callout = UILabel()
  private lazy var haptics = UIImpactFeedbackGenerator(style: .light, view: self)

  // A second finger commits the previous character, so only one path can be live.
  private var swipeTouch: UITouch?
  private var path: [CGPoint] = []
  private var travel: CGFloat = 0
  private var gliding: Bool { travel >= 1.75 }  // Keep adjacent-key slides as corrections.
  private var keyGrid = CGAffineTransform.identity
  private let trail = CAShapeLayer()

  override init(frame: CGRect) {
    super.init(frame: frame)
    // Fully transparent areas of a keyboard extension do not receive touches.
    backgroundColor = UIColor(white: 0.5, alpha: 0.001)
    isMultipleTouchEnabled = true
    callout.textAlignment = .center
    callout.textColor = Palette.ink
    callout.font = .systemFont(ofSize: 32)
    callout.backgroundColor = Palette.character
    callout.layer.cornerRadius = 10
    callout.layer.cornerCurve = .continuous
    callout.layer.masksToBounds = true
    callout.layer.borderWidth = 0.5
    callout.layer.borderColor = UIColor.gray.cgColor
    callout.isHidden = true
    callout.isAccessibilityElement = false
    trail.fillColor = nil
    trail.lineWidth = 5
    trail.lineCap = .round
    trail.lineJoin = .round
    trail.opacity = 0
    trail.zPosition = 1
    trail.masksToBounds = true
    layer.addSublayer(trail)
    globe.addAction(UIAction { [weak self] _ in self?.feedback() }, for: .touchDown)
    globe.accessibilityLabel = "switch keyboard."
  }
  required init?(coder: NSCoder) { nil }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil { haptics.prepare() }
  }

  func feedback() {
    haptics.impactOccurred()
    haptics.prepare()
  }

  func render(
    plane: Typing.Plane, field: Typing.Field, globe: Bool, shift: Typing.Shift.State,
    returnTitle: String?, returnEnabled: Bool
  ) {
    let rebuild = rows.isEmpty || plane != self.plane || field != self.field || globe != showsGlobe
    let relabel =
      rebuild || shift != self.shift || returnTitle != self.returnTitle
      || returnEnabled != self.returnEnabled
    self.plane = plane
    self.field = field
    showsGlobe = globe
    self.shift = shift
    self.returnTitle = returnTitle
    self.returnEnabled = returnEnabled
    if rebuild { build() }
    if relabel { for view in caps { style(view) } }
  }

  private func build() {
    swipeTouch = nil
    trail.removeAllAnimations()
    for view in subviews { view.removeFromSuperview() }
    rows = Typing.rows(plane, field: field, globe: showsGlobe).map { $0.map(CapView.init) }
    for view in caps {
      view.alpha = enabled || view.cap.key == .globe ? 1 : 0.35
      addSubview(view)
      if view.cap.key == .globe {
        view.isAccessibilityElement = false
        addSubview(globe)
      }
    }
    callout.isHidden = true
    addSubview(callout)
    // Fingers still down keep their meaning; only the highlighted view is gone.
    for touch in tracks.keys { tracks[touch]?.cap = nil }
    setNeedsLayout()
  }

  private func style(_ view: CapView) {
    let label = view.label
    var color = Palette.function
    var text = Palette.ink
    switch view.cap.key {
    case .character(let value):
      let shown = plane == .letters && shift != .off && value.count == 1 ? value.uppercased() : value
      color = Palette.character
      label.text = shown
      label.font = .systemFont(ofSize: value.count > 1 ? 16 : (plane == .letters ? 25 : 22))
      view.accessibilityLabel = shown
    case .shift:
      view.symbol(shift == .locked ? "capslock.fill" : (shift == .on ? "shift.fill" : "shift"))
      if shift != .off { color = Palette.character }
      view.accessibilityLabel = shift == .locked ? "caps lock." : "shift."
    case .delete:
      view.symbol("delete.left")
      view.accessibilityLabel = "delete."
    case .globe:
      view.symbol("globe")
    case .space:
      color = Palette.character
      label.text = "space"
      label.font = .systemFont(ofSize: 16)
      view.accessibilityLabel = "space."
    case .plane(let target):
      label.text = target == .letters ? "ABC" : (target == .numbers ? "123" : "#+=")
      label.font = .systemFont(ofSize: 16)
      view.accessibilityLabel =
        target == .letters ? "letters." : (target == .numbers ? "numbers." : "symbols.")
    case .enter:
      switch returnTitle {
      case "go", "search": view.symbol("magnifyingglass")
      case nil: view.symbol("return")
      default: view.symbol(nil)
      }
      label.text = returnTitle
      label.font = .systemFont(ofSize: 16, weight: .semibold)
      // A field with an action gets the solid key, as the system keyboard does in blue.
      if returnTitle != nil {
        color = Palette.ink
        text = Palette.paper
      }
      view.accessibilityLabel = (returnTitle ?? "return") + "."
      view.accessibilityTraits = returnEnabled ? .keyboardKey : [.keyboardKey, .notEnabled]
    }
    label.textColor = text.withAlphaComponent(view.cap.key == .enter && !returnEnabled ? 0.3 : 1)
    view.icon.tintColor = label.textColor
    view.backgroundColor = color
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard !rows.isEmpty else { return }
    let unit = (bounds.width - 3) / 10
    let height = bounds.height / CGFloat(rows.count)
    let gap = height > 46 ? 11.0 : 6.0
    for (index, row) in rows.enumerated() {
      let fixed = row.reduce(0.0) { $0 + $1.cap.width }
      let flexible = row.filter { $0.cap.width == Typing.Cap.flexible }.count
      // The bottom two rows of each plane push their outer keys to the edges.
      let spread = flexible == 0 && index == rows.count - 2
      let spare = 10 - fixed
      var x = 1.5 + (flexible == 0 && !spread ? CGFloat(spare) / 2 * unit : 0)
      for (column, view) in row.enumerated() {
        if spread && (column == 1 || column == row.count - 1) { x += CGFloat(spare) / 2 * unit }
        let units = view.cap.width == Typing.Cap.flexible ? spare / Double(flexible) : view.cap.width
        let width = CGFloat(units) * unit
        view.frame = CGRect(
          x: x + 3, y: CGFloat(index) * height + gap * 0.7, width: width - 6, height: height - gap)
        if view.cap.key == .globe { globe.frame = view.frame }
        x += width
      }
    }
    // The decoder's origin is Q's center; horizontal and vertical pitches differ.
    let origin = rows[0][0].center
    keyGrid = CGAffineTransform(a: unit, b: 0, c: 0, d: height, tx: origin.x, ty: origin.y)
    trail.frame = bounds
  }

  private func cap(at point: CGPoint) -> CapView? {
    guard !rows.isEmpty, bounds.height > 0 else { return nil }
    let index = Int(point.y / (bounds.height / CGFloat(rows.count)))
    let row = rows[min(rows.count - 1, max(0, index))]
    func distance(_ view: CapView) -> CGFloat {
      max(view.frame.minX - point.x, 0, point.x - view.frame.maxX)
    }
    return row.filter { $0.cap.key != .globe }.min { distance($0) < distance($1) }
  }

  private func highlight(_ view: CapView?, _ on: Bool) {
    guard let view else { return }
    if case .character(let value) = view.cap.key {
      if on {
        callout.text = view.label.text
        callout.font = .systemFont(ofSize: value.count > 1 ? 20 : 32)
        let width = max(view.frame.width + 18, 46)
        let height = view.frame.height + 8
        let x = min(max(view.frame.midX - width / 2, 1), bounds.width - width - 1)
        // The top row's callout rises over the dictation bar; nothing can leave the keyboard.
        callout.frame = CGRect(x: x, y: view.frame.minY - height - 2, width: width, height: height)
        callout.isHidden = false
        bringSubviewToFront(callout)
      } else if callout.text == view.label.text {
        callout.isHidden = true
      }
    } else {
      style(view)
      if on { view.backgroundColor = Palette.pressed }
    }
  }

  private func sample(_ touch: UITouch) {
    let point = touch.location(in: self).applying(keyGrid.inverted())
    if let last = path.last {
      let distance = hypot(point.x - last.x, point.y - last.y)
      guard distance >= 0.07 else { return }  // Ignore tiny movements while holding a key.
      travel += distance
    }
    path.append(point)
  }

  private func drawTrail() {
    // Only draw the moving tip. Core Animation fades it even if the finger stops.
    let tip = path.suffix(18)
    let stroke = CGMutablePath()
    var previous = tip[tip.startIndex].applying(keyGrid)
    stroke.move(to: previous)
    for sample in tip.dropFirst() {
      let point = sample.applying(keyGrid)
      let mid = CGPoint(x: (point.x + previous.x) / 2, y: (point.y + previous.y) / 2)
      stroke.addQuadCurve(to: mid, control: previous)
      previous = point
    }
    stroke.addLine(to: previous)
    trail.path = stroke
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 0.32
    fade.toValue = 0
    fade.duration = 0.22
    trail.add(fade, forKey: "fade")
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard enabled else { return }
    for touch in touches {
      guard let view = cap(at: touch.location(in: self)) else { continue }
      // The next key means the previous one is finished, even if its finger is still down.
      for other in tracks.keys { commit(other) }
      let key = view.cap.key
      UIDevice.current.playInputClick()
      feedback()
      tracks[touch] = Track(start: key, plane: plane, cap: view)
      highlight(view, true)
      switch key {
      case .character(let value) where plane == .letters && value.first?.isLetter == true
        && (field == .text || field == .search || field == .twitter):
        swipeTouch = touch
        travel = 0
        path.removeAll(keepingCapacity: true)
        sample(touch)
        trail.strokeColor = Palette.ink.resolvedColor(with: traitCollection).cgColor
      case .shift:
        delegate?.shiftDown(at: touch.timestamp)
      case .delete:
        delegate?.deleteBackward()
        startRepeating()
      case .plane(let target):
        delegate?.show(target)
      case .space:
        holding?.invalidate()
        holding = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
          MainActor.assumeIsolated { self?.startCursor(touch) }
        }
      default: break
      }
    }
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    for touch in touches {
      guard var track = tracks[touch], !track.committed else { continue }
      let point = touch.location(in: self)
      if let x = track.cursorX {
        let steps = Int((point.x - x) / 9)
        if steps != 0 {
          delegate?.moveCursor(steps)
          tracks[touch]?.cursorX = x + CGFloat(steps) * 9
        }
        continue
      }
      // Letters can be corrected by sliding; so can the slide from 123 to a symbol.
      switch track.start {
      case .character, .plane:
        if swipeTouch === touch {
          if let samples = event?.coalescedTouches(for: touch) {
            for sample in samples { self.sample(sample) }
          } else {
            sample(touch)
          }
          if gliding { drawTrail() }
        }
        let view = swipeTouch === touch && gliding ? nil : cap(at: point)
        guard view !== track.cap else { continue }
        highlight(track.cap, false)
        track.cap = view
        highlight(view, true)
        tracks[touch] = track
      default: break
      }
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    for touch in touches {
      commit(touch)
      guard let track = tracks.removeValue(forKey: touch) else { continue }
      switch track.start {
      case .delete: stopRepeating()
      case .shift: delegate?.shiftUp(typed: track.typed)
      default: break
      }
      highlight(track.cap, false)
    }
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    for touch in touches {
      guard let track = tracks.removeValue(forKey: touch) else { continue }
      if swipeTouch === touch {
        swipeTouch = nil
        trail.removeAllAnimations()
      }
      if track.start == .delete { stopRepeating() }
      if track.start == .space { holding?.invalidate() }
      highlight(track.cap, false)
    }
  }

  func cancelTouches() { touchesCancelled(Set(tracks.keys), with: nil) }

  // Text is entered when the finger lifts, or as soon as another key is touched.
  private func commit(_ touch: UITouch) {
    guard let track = tracks[touch], !track.committed else { return }
    var held = false
    for (other, value) in tracks where other != touch && value.start == .shift {
      held = true
      tracks[other]?.typed = true
    }
    switch track.start {
    case .character:
      tracks[touch]?.committed = true
      highlight(track.cap, false)
      var target = track.cap
      if swipeTouch === touch {
        swipeTouch = nil
        sample(touch)
        if gliding {
          target = cap(at: touch.location(in: self))
          if case .character(let value) = target?.cap.key, value.first?.isLetter == true,
            delegate?.swipe(path, holdingShift: held) == true
          { return }
        }
      }
      if case .character(let value) = target?.cap.key {
        delegate?.type(value, holdingShift: held)
      }
    case .space:
      tracks[touch]?.committed = true
      holding?.invalidate()
      highlight(track.cap, false)
      if track.cursorX == nil { delegate?.space() }
    case .enter:
      tracks[touch]?.committed = true
      highlight(track.cap, false)
      delegate?.enter()
    case .plane:
      // Sliding off the plane key onto a character types it and comes back.
      if case .character(let value) = track.cap?.cap.key {
        tracks[touch]?.committed = true
        highlight(track.cap, false)
        delegate?.type(value, holdingShift: held)
        delegate?.show(track.plane)
      }
    case .shift, .delete, .globe:
      break
    }
  }

  private func startCursor(_ touch: UITouch) {
    guard let track = tracks[touch], !track.committed, track.start == .space else { return }
    tracks[touch]?.cursorX = touch.location(in: self).x
    UIDevice.current.playInputClick()
    feedback()
  }

  private func startRepeating() {
    stopRepeating()
    repeater = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.repeatDelete() }
    }
  }
  private func repeatDelete() {
    repeats += 1
    let words = repeats > Typing.charactersBeforeWords
    if words { delegate?.deleteWord() } else { delegate?.deleteBackward() }
    UIDevice.current.playInputClick()
    feedback()
    repeater = Timer.scheduledTimer(withTimeInterval: words ? 0.3 : 0.1, repeats: false) {
      [weak self] _ in
      MainActor.assumeIsolated { self?.repeatDelete() }
    }
  }
  private func stopRepeating() {
    repeater?.invalidate()
    repeater = nil
    repeats = 0
  }
}
