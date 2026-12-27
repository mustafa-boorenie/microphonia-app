import AVFoundation
import SwiftUI

// The URL can arrive before the scene is active on a cold launch, or afterwards.
struct KeyboardHandoff: ViewModifier {
  @EnvironmentObject private var s: Studio
  @Environment(\.scenePhase) private var phase
  @State private var shown = false

  func body(content: Content) -> some View {
    content
      #if !APP_STORE
        .onOpenURL { url in
          if url == Bridge.armURL { s.keyboardRequested = true }
        }
      #endif
      .onChange(of: s.keyboardRequested && phase == .active, initial: true) { _, ready in
        guard ready else { return }
        s.keyboardRequested = false
        s.section = .dictate
        shown = true
      }
      .onChange(of: phase) { _, value in
        if value == .background { shown = false }
      }
      .fullScreenCover(isPresented: $shown) { KeyboardSetup().environmentObject(s) }
  }
}

private struct KeyboardSetup: View {
  @EnvironmentObject private var s: Studio
  @Environment(\.dismiss) private var dismiss
  @State private var preparing = true
  @State private var problem: String?

  var body: some View {
    TimelineView(.explicit([s.armedUntil ?? .now])) { _ in
      screen(at: Date())
    }
  }

  private func screen(at now: Date) -> some View {
    let idleMic = s.armedUntil != nil && !s.busy && s.active == nil
    let expired = s.armedUntil.map { $0 <= now } ?? false
    return GeometryReader { geometry in
      ScrollView {
        VStack(spacing: 24) {
          Spacer(minLength: 12)
          if preparing {
            ProgressView().controlSize(.large)
            heading("preparing the keyboard mic.")
            if s.busy { Text(s.status).foregroundStyle(.secondary) }
          } else if problem != nil || !idleMic || expired {
            badge("mic.slash.fill")
            heading("keyboard mic isn’t ready.")
            if AVCaptureDevice.authorizationStatus(for: .audio) == .denied,
              let url = URL(string: UIApplication.openSettingsURLString)
            {
              Text("allow microphone access in settings, then tap the keyboard icon in dictation.")
                .foregroundStyle(.secondary)
              Link("open settings.", destination: url).buttonStyle(.bordered)
            } else {
              Text(problem ?? (expired ? "time’s up." : s.status)).foregroundStyle(.secondary)
              Button("try again.") { preparing = true }
                .buttonStyle(.bordered).disabled(s.busy || s.active != nil || s.comparisonID != nil)
            }
          } else if let expiry = s.armedUntil {
            badge("mic.fill")
            heading("keyboard mic is ready.")
            Text(timerInterval: now...expiry, countsDown: true)
              .font(.title.monospacedDigit()).accessibilityHint("time left to start")
            Text("switch back to your writing app. tap the text field, choose the microphonia. keyboard with the globe key, then tap the mic.")
              .font(.title3).fixedSize(horizontal: false, vertical: true)
            Image(systemName: "globe").font(.title).accessibilityHidden(true)
            Spacer(minLength: 12)
            KeyboardWindow()
              .padding(PhoneTheme.inset)
              .background(PhoneTheme.card, in: RoundedRectangle(cornerRadius: PhoneTheme.radius))
          }
          if !preparing {
            VStack(spacing: 4) {
              Menu {
                SpeechLanguagePicker()
              } label: {
                Label(s.language.label, systemImage: "globe").frame(minHeight: 44)
              }
              .accessibilityLabel("spoken language, \(s.language.label)")
              .onChange(of: s.language) { _, _ in preparing = true }
              if s.language == .automatic {
                Text(SpeechLanguagePicker.automaticInfo).font(.footnote).foregroundStyle(.secondary)
              } else if let download = SpeechLanguagePicker.automaticDownload {
                Text("choosing auto starts a \(download)").font(.footnote).foregroundStyle(.secondary)
              }
            }
          }
          Spacer(minLength: 12)
          Button {
            if s.armedUntil != nil, s.active == nil, !s.busy { s.cancel() }
            dismiss()
          } label: {
            Text(idleMic ? "turn off mic." : "close.")
              .font(.headline).frame(maxWidth: .infinity, minHeight: 54)
              .foregroundStyle(PhoneTheme.card).background(Color.primary, in: Capsule())
          }.buttonStyle(.plain)
        }
        .frame(maxWidth: 440)
        .padding(24).frame(maxWidth: .infinity, minHeight: geometry.size.height)
      }
    }
    .background(PhoneTheme.paper.ignoresSafeArea())
    .multilineTextAlignment(.center)
    .tint(.primary)
    .task(id: preparing) {
      guard preparing else { return }
      problem = await s.armForKeyboard()
      preparing = false
    }
  }

  private func badge(_ symbol: String) -> some View {
    Image(systemName: symbol).font(.system(size: 34, weight: .medium))
      .foregroundStyle(PhoneTheme.card).frame(width: 84, height: 84)
      .background(Color.primary, in: Circle()).accessibilityHidden(true)
  }

  private func heading(_ title: String) -> some View {
    Text(title).font(.system(.largeTitle, design: .serif, weight: .medium))
      .accessibilityAddTraits(.isHeader)
  }
}

struct KeyboardDuration: View {
  @EnvironmentObject private var s: Studio

  var body: some View {
    Picker("keyboard mic duration.", selection: $s.armMinutes) {
      Text("once.").tag(0)
      Text("5 min.").tag(5)
      Text("15 min.").tag(15)
      Text("1 hour.").tag(60)
    }
  }
}

struct KeyboardWindow: View {
  @EnvironmentObject private var s: Studio

  var body: some View {
    VStack(spacing: 12) {
      Text("keyboard mic duration.").font(.subheadline.weight(.medium))
      KeyboardDuration().pickerStyle(.segmented)
      Text(s.armMinutes == 0
        ? "go back within 30 seconds. for more than one message, choose a timer here or in the keyboard’s sliders menu."
        : "dictate again without reopening the app. the mic and orange dot stay on for \(s.armMinutes) minutes after each recording.")
        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }
  }
}
