import Foundation

enum PreferencesPage: String, CaseIterable {
  case general = "general."
  case speech = "speech & cleanup."
  case styles = "writing styles."
  case connection = "connections."
  case performance = "performance."
  case privacy = "privacy."
  var icon: String {
    switch self {
    case .general: return "slider.horizontal.3"
    case .speech: return "mic"
    case .styles: return "textformat"
    case .connection: return "desktopcomputer"
    case .performance: return "gauge.with.dots.needle.50percent"
    case .privacy: return "hand.raised"
    }
  }
  func matches(_ query: String) -> Bool {
    let tags: String
    switch self {
    case .general:
      tags =
        "accessibility permission set up dictation change reset test quick setup swap shortcuts hold to talk push toggle hands free hands-free dictation right left option ⌥ control ⌃ command ⌘ shift ⇧ mouse button fn function hotkey key keyboard scratchpad bar audio music mute video silence theme appearance name"
    case .speech:
      tags =
        "language microphone model openwhispr basic automatic natural speed download compare apple intelligence prepare offline"
    case .styles: tags = "writing instructions medical developer custom per-app"
    case .connection: tags = "tailscale receiver pair mac iphone remote phone sync"
    case .performance:
      tags =
        "history speed metrics latency milliseconds session benchmark memory footprint failures handoff export"
    case .privacy: tags = "data storage app names destinations remove"
    }
    let keywords = rawValue + " " + tags
    return query.split(whereSeparator: \.isWhitespace).allSatisfy {
      keywords.localizedCaseInsensitiveContains(String($0))
    }
  }
}
