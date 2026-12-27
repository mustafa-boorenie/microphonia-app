import AppIntents
import UIKit

// iOS only opens the mic for an app in front, so the starting actions launch microphonia first.
// Running the same action again finishes the recording.
@MainActor private func dictate(_ mode: Studio.Mode) async -> IntentDialog {
  for _ in 0..<40 where UIApplication.shared.applicationState != .active {
    try? await Task.sleep(for: .milliseconds(50))
  }
  let s = Studio.shared
  if let active = s.active, active != mode { return "finish the current recording first." }
  s.section = .dictate
  await s.toggle(mode)
  return "\(s.status)"
}

struct ToggleDictation: AppIntent {
  static var title: LocalizedStringResource = "dictate."
  static var description = IntentDescription(
    "record on this iphone. the result is copied and saved to history.")
  static var openAppWhenRun: Bool = true
  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    .result(dialog: await dictate(.clipboard))
  }
}
struct ToggleNote: AppIntent {
  static var title: LocalizedStringResource = "dictate to scratchpad."
  static var description = IntentDescription("record on this iphone into a new note.")
  static var openAppWhenRun: Bool = true
  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    .result(dialog: await dictate(.note))
  }
}
struct ToggleRemote: AppIntent {
  static var title: LocalizedStringResource = "toggle mac dictation."
  static var description = IntentDescription(
    "start or finish a dictation at the focused mac cursor.")
  static var openAppWhenRun: Bool = true
  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    .result(dialog: await dictate(.remote))
  }
}
// The type name is what existing shortcuts refer to.
struct CancelRemote: AppIntent {
  static var title: LocalizedStringResource = "cancel dictation."
  static var description = IntentDescription("discard the current recording.")
  static var openAppWhenRun: Bool = false
  @MainActor func perform() async throws -> some IntentResult {
    if let active = Studio.shared.active, active != .comparison { Studio.shared.cancel() }
    return .result()
  }
}
struct FlowShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: ToggleDictation(), phrases: ["dictate with \(.applicationName)"],
      shortTitle: "dictate.", systemImageName: "mic")
    AppShortcut(
      intent: ToggleNote(), phrases: ["dictate to scratchpad in \(.applicationName)"],
      shortTitle: "dictate to scratchpad.", systemImageName: "note.text")
    AppShortcut(
      intent: ToggleRemote(), phrases: ["toggle mac dictation in \(.applicationName)"],
      shortTitle: "toggle mac dictation.", systemImageName: "desktopcomputer")
    AppShortcut(
      intent: CancelRemote(), phrases: ["cancel dictation in \(.applicationName)"],
      shortTitle: "cancel dictation.", systemImageName: "xmark")
  }
}
