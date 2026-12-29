import SwiftUI

struct SpeakerSettings: View {
  @EnvironmentObject private var s: Studio
  @AppStorage("speakerFilterEnabled") private var enabled = false
  @State private var enrolled = SpeakerFilter.enrolled
  @State private var consent = false
  @State private var attempted = false
  @State private var confirmDelete = false
  @State private var deleting = false
  @State private var deletionFailed = false

  private var unavailable: Bool {
    deleting || s.busy || s.active != nil || s.armedUntil != nil || s.comparisonID != nil
  }

  var body: some View {
    Form {
      Section {
        if enrolled {
          Toggle("keep only my voice.", isOn: $enabled).disabled(unavailable)
        }
        Text("the filter compares speech with your voice profile and skips parts that don’t match before transcription.")
        Text("other voices can slip through when people talk over each other. short or whispered phrases may be missed. this isn’t a security check.")
          .font(.subheadline).foregroundStyle(.secondary)
      }.listRowBackground(PhoneTheme.card)

      Section {
        Text("your voice profile stays on this phone. the setup recording is deleted after processing. you can delete the profile here at any time.")
        if enrolled {
          Button("delete voice profile.", role: .destructive) { confirmDelete = true }
            .disabled(unavailable)
            .confirmationDialog("delete your voice profile and turn off the filter?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
              Button("delete profile.", role: .destructive) { deleteProfile() }
              Button("cancel.", role: .cancel) {}
            }
          if deletionFailed { Text("couldn’t delete your voice profile. try again.") }
        } else if !s.enrolling {
          Toggle("i agree to save a profile of my own voice and turn on the filter.", isOn: $consent)
            .disabled(unavailable)
        }
      }.listRowBackground(PhoneTheme.card)

      if !enrolled {
        Section {
          Text("find a quiet place. read this aloud in your normal voice for 8 to 12 seconds. recording stops automatically at 12 seconds.")
            .font(.subheadline).foregroundStyle(.secondary)
          Text("“on my way home today, i’ll stop at the market for fresh bread and a few apples. after dinner, let’s take a walk by the river.”")
            .font(.title3.weight(.medium))
          if s.enrolling {
            if s.enrollmentRecording {
              TimelineView(.periodic(from: s.started, by: 0.2)) { context in
                let seconds = min(12, max(0, context.date.timeIntervalSince(s.started)))
                VStack(alignment: .leading, spacing: 12) {
                  ProgressView(value: seconds, total: 12) {
                    Text("recording. \(Int(seconds)) of 12 seconds.").monospacedDigit()
                  }
                  Button("stop and save.", systemImage: "stop.fill") { s.finishEnrollment() }
                    .disabled(seconds < 8).buttonStyle(.bordered)
                }
              }
            }
            Button("cancel.", role: .cancel) { s.cancelEnrollment() }
          } else {
            Button("record my voice.", systemImage: "mic.fill") {
              attempted = true
              s.startEnrollment()
            }.disabled(!consent || unavailable)
          }
        }.listRowBackground(PhoneTheme.card)
      }

      if attempted && !s.enrollmentMessage.isEmpty {
        Text(s.enrollmentMessage).listRowBackground(PhoneTheme.card)
      } else if unavailable && !s.enrolling && !deleting {
        Text("finish your current session before changing the voice filter.")
          .listRowBackground(PhoneTheme.card)
      }
    }
    .navigationTitle("voice filter.")
    .onChange(of: s.busy, initial: true) {
      if !s.busy { enrolled = SpeakerFilter.enrolled }
    }
    .onChange(of: enabled) {
      if !enabled { attempted = false }
    }
    .onDisappear { s.cancelEnrollment() }
  }

  private func deleteProfile() {
    deleting = true
    deletionFailed = false
    attempted = false
    Task {
      defer { deleting = false }
      do {
        try await SpeakerFilter.shared.remove()
        enabled = false
        consent = false
        enrolled = false
      } catch {
        deletionFailed = true
      }
    }
  }
}
