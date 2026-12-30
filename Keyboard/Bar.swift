import SwiftUI

// Smooth audio-reactive waveform driven on its own animation clock so live mic
// levels never trigger SwiftUI view hierarchy invalidation in the keyboard bar.
private final class BarWaveform {
  static let step = 0.075
  private var samples: [Float] = []
  private var envelope: Float = 0
  private var elapsed = 0.0
  private var last: Date?

  func heights(at date: Date, level: Float, bars: Int, flowing: Bool) -> [Float] {
    if samples.count != bars {
      samples = Array(repeating: 0, count: max(0, bars - samples.count)) + samples.suffix(bars)
    }
    let delta = min(0.25, max(0, date.timeIntervalSince(last ?? date)))
    last = date
    let target = min(1, max(0, level))
    envelope += (target - envelope) * Float(1 - exp(-delta / (target > envelope ? 0.05 : 0.16)))
    elapsed += delta
    while elapsed >= Self.step {
      elapsed -= Self.step
      samples.removeFirst()
      samples.append(envelope)
    }
    guard flowing else { return samples }
    let phase = Float(elapsed / Self.step)
    return samples.indices.map { i in
      let next = i + 1 < samples.count ? samples[i + 1] : envelope
      return samples[i] + (next - samples[i]) * phase
    }
  }
}

private struct KeyboardWave: View {
  let level: @MainActor () -> Float
  @State private var wave = BarWaveform()
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    TimelineView(.animation(minimumInterval: reduced ? BarWaveform.step : nil)) { timeline in
      let bars = 12
      let heights = wave.heights(at: timeline.date, level: level(), bars: bars, flowing: !reduced)
      HStack(spacing: 2.5) {
        ForEach(heights.indices, id: \.self) { i in
          let center = 1.0 - abs(Double(i) - Double(bars - 1) / 2.0) / (Double(bars) / 2.0)
          let shape = 0.45 + 0.55 * center
          Capsule()
            .fill(Color(Palette.ink))
            .frame(width: 2.5, height: 3 + CGFloat(heights[i]) * 12 * CGFloat(shape))
            .opacity(0.38 + 0.62 * shape)
        }
      }
    }
    .frame(height: 18)
    .fixedSize()
    .accessibilityHidden(true)
  }
}

private struct PressScaleStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.93 : 1)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

// The space between the style and mic controls is shared by swipe choices, live waveform, and status.
@MainActor final class BarModel: ObservableObject {
  enum Mode: Equatable {
    case locked  // no full access
    case secure
    case ready
    case starting
    case listening(since: Date)
    case transcribing
    case inserted
    case busy
    case fallbackRequired  // Lockdown Mode or mic permission needed in main app
  }
  struct Content: Equatable {
    var mode = Mode.ready
    var message: String?
    var style = Style.veryCasual
    var language = SpeechLanguage.english
    var cancellable = false
    var words: [String] = []
    var hostArmed = false
  }
  @Published private(set) var content = Content()
  // Read by TimelineView inside KeyboardWave without triggering Bar body rebuilds.
  var liveLevel: Float = 0

  func show(_ next: Content) {
    if next != content { content = next }
  }
}

struct Bar: View {
  @ObservedObject var model: BarModel
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduced
  #if !APP_STORE
    @Environment(\.openURL) private var openURL
  #endif
  var activate: () -> Void
  var toggle: () -> Void
  var cancel: () -> Void
  var choose: (Style) -> Void
  var replace: (String) -> Void
  var setMicMinutes: ((Int) -> Void)? = nil

  private var content: BarModel.Content { model.content }
  private var transition: Animation? { reduced ? nil : .easeInOut(duration: 0.18) }

  var body: some View {
    HStack(spacing: 4) {
      leadingControl
      middle
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      trailingControl
        .padding(.trailing, 14)
    }
    .padding(.leading, 4)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .foregroundStyle(Color(Palette.ink))
    .animation(transition, value: content.mode)
    .animation(transition, value: content.message)
    .animation(transition, value: content.words)
  }

  @ViewBuilder private var leadingControl: some View {
    if content.cancellable {
      Button(action: cancel) {
        Image(systemName: "xmark")
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(Color(Palette.ink).opacity(0.8))
          .frame(width: 44, height: 40)
          .contentShape(Rectangle())
      }
      .buttonStyle(PressScaleStyle())
      .accessibilityLabel("cancel.")
      .transition(.opacity)
    } else {
      Menu {
        if content.language.allowsEnglishStyle {
          if content.language == .automatic { Text("auto. styles apply only to english.") }
          Picker("style.", selection: Binding(get: { content.style }, set: choose)) {
            ForEach(Style.allCases, id: \.self) { Text($0.label).tag($0) }
          }
        } else {
          Text("dictation: \(content.language.label) verbatim. switch language in the app.")
        }
        if content.hostArmed, let setMicMinutes {
          Section("background mic.") {
            Button { setMicMinutes(0) } label: {
              Label("turn off background mic.", systemImage: "mic.slash")
            }
          }
        }
      } label: {
        Image(systemName: "slider.horizontal.3")
          .font(.system(size: 16, weight: .medium))
          .foregroundStyle(Color(Palette.ink).opacity(0.75))
          .frame(width: 44, height: 40)
          .contentShape(Rectangle())
      }
      .accessibilityLabel(menuLabel)
      .transition(.opacity)
    }
  }

  private var menuLabel: String {
    switch content.language {
    case .automatic: return "auto. english style, \(content.style.label)"
    case .english: return "style, \(content.style.label)"
    case .arabic, .spanish:
      return "dictation: \(content.language.label) verbatim. switch language in the app."
    }
  }

  @ViewBuilder private var middle: some View {
    if let message = content.message {
      Text(message)
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(Color(Palette.ink).opacity(0.72))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .transition(.opacity)
    } else if case .listening(let since) = content.mode {
      HStack(spacing: 9) {
        KeyboardWave(level: { model.liveLevel })
        Text(since, style: .timer)
          .font(.system(size: 12.5, weight: .medium).monospacedDigit())
          .foregroundStyle(Color(Palette.ink).opacity(0.65))
          .fixedSize()
      }
      .transition(.opacity)
    } else if content.mode == .starting || content.mode == .transcribing {
      HStack(spacing: 6) {
        ProgressView()
          .controlSize(.mini)
          .tint(Color(Palette.ink))
        Text(content.mode == .starting ? "listening…" : "cleaning…")
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(Color(Palette.ink).opacity(0.7))
      }
      .transition(.opacity)
    } else if !content.words.isEmpty {
      HStack(spacing: 2) {
        ForEach(content.words, id: \.self) { word in
          Button { replace(word) } label: {
            Text(word)
              .lineLimit(1)
              .minimumScaleFactor(0.75)
              .font(.system(size: 15, weight: word == content.words.first ? .semibold : .regular))
              .frame(maxWidth: .infinity)
              .frame(height: 36)
              .contentShape(Rectangle())
          }
          .buttonStyle(PressScaleStyle())
        }
      }
      .transition(.opacity)
    } else {
      switch content.mode {
      case .locked:
        Text("allow full access in settings to dictate.")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(Color(Palette.ink).opacity(0.65))
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      case .secure:
        EmptyView()
      case .busy:
        Text("microphonia is busy.")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(Color(Palette.ink).opacity(0.65))
      case .fallbackRequired:
        #if !APP_STORE
          Button {
            activate()
            openURL(Bridge.armURL)
          } label: {
            Text("open microphonia to allow mic.")
              .font(.system(size: 12, weight: .semibold))
              .foregroundStyle(Color(Palette.ink))
              .padding(.horizontal, 10)
              .frame(height: 28)
              .background(Color(Palette.ink).opacity(scheme == .dark ? 0.14 : 0.08), in: Capsule())
          }
          .buttonStyle(PressScaleStyle())
        #else
          Text("allow mic in microphonia app.")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color(Palette.ink).opacity(0.7))
        #endif
      default:
        Color.clear
      }
    }
  }

  @ViewBuilder private var trailingControl: some View {
    switch content.mode {
    case .ready:
      Button(action: toggle) {
        micBadge(symbol: "mic.fill", active: false, loading: false)
      }
      .buttonStyle(PressScaleStyle())
      .accessibilityLabel("dictate.")
    case .listening:
      Button(action: toggle) {
        micBadge(symbol: "stop.fill", active: true, loading: false)
      }
      .buttonStyle(PressScaleStyle())
      .accessibilityLabel("finish dictation.")
    case .starting, .transcribing:
      micBadge(symbol: nil, active: true, loading: true)
        .accessibilityLabel(content.mode == .starting ? "starting…" : "transcribing…")
    case .inserted:
      micBadge(symbol: "checkmark", active: true, loading: false)
        .accessibilityLabel("inserted.")
    case .fallbackRequired:
      #if !APP_STORE
        Button {
          activate()
          openURL(Bridge.armURL)
        } label: {
          micBadge(symbol: "mic.fill", active: false, loading: false)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("open microphonia to enable microphone.")
      #else
        Button(action: activate) {
          micBadge(symbol: "mic.slash.fill", active: false, loading: false)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("microphone permission needed.")
      #endif
    case .locked, .secure, .busy:
      micBadge(symbol: "mic.slash.fill", active: false, loading: false)
        .opacity(0.38)
        .accessibilityHidden(true)
    }
  }

  private func micBadge(symbol: String?, active: Bool, loading: Bool) -> some View {
    let fill: Color = active ? Color(Palette.ink) : .black
    let glyph: Color = active ? Color(Palette.paper) : .white
    let stroke: Color = active
      ? Color(Palette.ink).opacity(0.2)
      : Color.white.opacity(scheme == .dark ? 0.32 : 0.14)
    return ZStack {
      Circle()
        .fill(fill)
        .overlay(Circle().strokeBorder(stroke, lineWidth: 0.6))
      if loading {
        ProgressView()
          .controlSize(.small)
          .tint(glyph)
      } else if let symbol {
        Image(systemName: symbol)
          .font(.system(size: symbol == "stop.fill" ? 14 : 18, weight: .medium))
          .foregroundStyle(glyph)
          .contentTransition(.symbolEffect(.replace))
      }
    }
    .frame(width: 40, height: 40)
    .frame(width: 44, height: 44)
    .contentShape(Rectangle())
  }
}
