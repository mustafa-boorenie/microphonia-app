import AVFoundation
import AppKit
import ApplicationServices
import SwiftUI

/// Walks through everything dictation needs and ends with a live trial.
struct SetupGuide: View {
  @EnvironmentObject private var s: Studio
  @ObservedObject private var keys = Shortcuts.shared
  @Environment(\.dismiss) private var dismiss
  @State private var mic = AVCaptureDevice.authorizationStatus(for: .audio)
  @State private var trusted = AXIsProcessTrusted()
  @State private var trial = ""
  @FocusState private var typing: Bool
  private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

  var body: some View {
    VStack(spacing: 0) {
      Form {
        Section("1. microphone and speech.") {
          if mic == .authorized && !s.needsPreparation {
            done("microphone allowed.")
          } else if mic == .denied || mic == .restricted {
            Text("turn on microphonia under microphone in system settings.")
            Button("open microphone settings.") { openPrivacy("Microphone") }
          } else {
            Button("allow microphone and prepare speech.") { Task { await s.prepare() } }
              .disabled(s.busy)
          }
        }
        Section("2. accessibility.") {
          if trusted {
            done("accessibility is on.")
          } else {
            Text(
              "microphonia needs this to type into other apps and to notice single keys such as right ⌥ while you’re in them."
            )
            Text("1. click open accessibility settings.")
            Text("2. turn on microphoniamac in the list.")
            Text("3. not listed? click + and choose the file that show app in finder highlights.")
            Text(
              "4. already on but still not detected here? remove it with −, add it again, then reopen microphonia."
            )
            HStack {
              Button("open accessibility settings.") { openPrivacy("Accessibility") }
                .buttonStyle(.borderedProminent)
              Button("show app in finder.") {
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
              }
            }
            Label("waiting for access. this updates by itself.", systemImage: "hourglass")
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        Section("3. choose your keys.") {
          ShortcutRow(action: .toggle)
          ShortcutRow(action: .hold)
          ShortcutFeedback()
        }
        .modifier(ShortcutCapture())
        Section("4. try it here.") {
          Text(
            "click in the box. press \(keys.toggle.name), speak, then press it again. or hold \(keys.hold.name) to talk, or double-tap it to keep recording."
          )
          TextEditor(text: $trial).focused($typing).frame(height: 72)
            .accessibilityLabel("dictation trial.")
          if s.capturing {
            Label("listening…", systemImage: "waveform")
              .foregroundStyle(.primary)
          } else if s.status != "ready." {
            Text(s.status).font(.callout).foregroundStyle(.secondary)
          }
          Button("then try it in textedit.") {
            if let app = NSWorkspace.shared.urlForApplication(
              withBundleIdentifier: "com.apple.TextEdit")
            {
              NSWorkspace.shared.openApplication(at: app, configuration: .init())
            }
          }.disabled(!trusted)
        }
      }.formStyle(.grouped)
      Divider()
      HStack {
        Spacer()
        Button("done.") { dismiss() }.keyboardShortcut(.cancelAction)
      }.padding(12)
    }
    .frame(width: 560, height: 600)
    .defaultFocus($typing, true)
    .onReceive(poll) { _ in
      mic = AVCaptureDevice.authorizationStatus(for: .audio)
      trusted = AXIsProcessTrusted()
    }
  }

  private func done(_ title: String) -> some View {
    Label(title, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
  }

  private func openPrivacy(_ pane: String) {
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane)
    {
      NSWorkspace.shared.open(url)
    }
  }
}
