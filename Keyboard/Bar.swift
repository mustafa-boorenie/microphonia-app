import SwiftUI

// The space between the style and mic controls is shared by swipe choices and status.
final class BarModel: ObservableObject {
  enum Mode: Equatable {
    case locked  // no full access
    case secure
    case asleep  // the app is not holding the mic
    case ready, starting, listening(since: Date), transcribing, busy
  }
  struct Content: Equatable {
    var mode = Mode.asleep
    var message: String?
    var style = Style.veryCasual
    var language = SpeechLanguage.english
    var cancellable = false
    var words: [String] = []
  }
  @Published private(set) var content = Content()
  func show(_ next: Content) {
    if next != content { content = next }
  }
}

struct Bar: View {
  @ObservedObject var model: BarModel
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

  var body: some View {
    HStack(spacing: 0) {
      if content.cancellable {
        Button(action: cancel) {
          Image(systemName: "xmark").frame(width: 44, height: 36).contentShape(Rectangle())
        }.accessibilityLabel("cancel.")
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
          if content.mode == .ready, let setMicMinutes {
            Section("keyboard mic. orange dot stays on.") {
              Button("keep on for 5 min.") { setMicMinutes(5) }
              Button("keep on for 15 min.") { setMicMinutes(15) }
              Button("keep on for 1 hour.") { setMicMinutes(60) }
              Button("always ready · mic stays on.") { setMicMinutes(-1) }
              Button { setMicMinutes(0) } label: {
                Label("turn off mic.", systemImage: "mic.slash")
              }
            }
          }
        } label: {
          Image(systemName: "slider.horizontal.3")
            .frame(width: 44, height: 36).contentShape(Rectangle())
        }.accessibilityLabel(menuLabel)
      }
      middle.frame(maxWidth: .infinity)
      transcribe.padding(.trailing, 14)
    }
    .buttonStyle(.plain)
    .foregroundStyle(Color(Palette.ink))
    .padding(.horizontal, 2)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var menuLabel: String {
    let title = switch content.language {
    case .automatic: "auto. english style, \(content.style.label)"
    case .english: "style, \(content.style.label)"
    case .arabic, .spanish: "dictation: \(content.language.label) verbatim. switch language in the app."
    }
    return content.mode == .ready ? title + " keyboard mic." : title
  }

  @ViewBuilder private var middle: some View {
    if let message = content.message {
      notice(message)
    } else if case .listening(let since) = content.mode {
      Text(since, style: .timer).monospacedDigit().font(.subheadline)
    } else if !content.words.isEmpty {
      HStack(spacing: 0) {
        ForEach(content.words, id: \.self) { word in
          Button { replace(word) } label: {
            Text(word).lineLimit(1).minimumScaleFactor(0.7)
              .font(.callout.weight(word == content.words.first ? .semibold : .regular))
              .frame(maxWidth: .infinity).frame(height: 36).contentShape(Rectangle())
          }
        }
      }
    } else {
      switch content.mode {
      case .locked: notice("turn on full access in settings to speak.")
      case .secure: notice("no dictation in secure fields.")
      case .busy: notice("microphonia. is busy.")
      #if APP_STORE
        case .asleep: notice("run the “keyboard dictation.” shortcut\nto start and stop.")
      #endif
      default: Color.clear
      }
    }
  }

  private func notice(_ message: String) -> some View {
    Text(message).font(.footnote).lineLimit(2).minimumScaleFactor(0.8)
      .multilineTextAlignment(.center)
  }

  @ViewBuilder private var transcribe: some View {
    switch content.mode {
    case .asleep:
      #if APP_STORE
        Button(action: activate) { control("questionmark.circle") }
          .accessibilityLabel("how to enable the mic without the shortcut.")
      #else
        Button {
          activate()
          openURL(Bridge.armURL)
        } label: { control("mic.fill") }
          .accessibilityLabel("speak.")
          .accessibilityHint("opens microphonia. to turn on the mic, then swipe back.")
      #endif
    case .ready:
      Button(action: toggle) { control("mic.fill") }.accessibilityLabel("speak.")
    case .listening:
      Button(action: toggle) { control("stop.fill") }.accessibilityLabel("finish dictation.")
    case .starting, .transcribing:
      control(nil).accessibilityLabel(content.mode == .starting ? "starting…" : "transcribing…")
    case .busy, .locked, .secure:
      control("mic.slash.fill").opacity(0.5).accessibilityHidden(true)
    }
  }

  private func control(_ symbol: String?) -> some View {
    ZStack {
      Circle().fill(.black).overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 0.5))
      if let symbol {
        Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(.white)
      } else {
        ProgressView().controlSize(.small).tint(.white)
      }
    }
    .frame(width: 40, height: 40)
    .frame(width: 44, height: 44)
    .contentShape(Rectangle())
  }
}
