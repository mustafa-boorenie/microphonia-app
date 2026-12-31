import AVFoundation
import Combine
import FoundationModels
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
  import AppKit
#endif

@main struct MicrophoniaApp: App {
  @StateObject private var studio = Studio.shared
  @Environment(\.scenePhase) private var phase
  #if os(macOS)
    @NSApplicationDelegateAdaptor(Desktop.self) var desktop
  #else
    @StateObject private var tips = MakerTipStore()
  #endif
  var body: some Scene {
    #if os(macOS)
      Window("microphonia.", id: "home") {
        Home().environmentObject(studio).frame(minWidth: 795, minHeight: 565)
      }
      .defaultSize(width: 1100, height: 760)
      .windowStyle(.hiddenTitleBar)
      .onChange(of: phase) { _, value in if value != .active { studio.save() } }
      .commands {
        CommandGroup(replacing: .appSettings) {
          Button("settings…") {
            studio.showSettings()
            studio.openHome?()
            NSApp.activate(ignoringOtherApps: true)
          }.keyboardShortcut(",", modifiers: .command)
        }
      }
    #else
      WindowGroup("microphonia.", id: "home") {
        Home().modifier(KeyboardHandoff()).environmentObject(studio).environmentObject(tips)
      }.onChange(of: phase) { _, value in if value != .active { studio.save() } }
    #endif
    #if os(macOS)
      MenuBarExtra("microphonia.", systemImage: "waveform") { Tray().environmentObject(studio) }
    #endif
  }
}

#if os(macOS)
  struct Tray: View {
    @Environment(\.openWindow) var open
    @EnvironmentObject var s: Studio
    var body: some View {
      Text(s.status)
      Button("open microphonia.") {
        open(id: "home")
        NSApp.activate(ignoringOtherApps: true)
      }
      Button("scratchpad.") {
        s.section = .notes
        open(id: "home")
        NSApp.activate(ignoringOtherApps: true)
      }
      Button("dictation shortcuts…") {
        s.showSettings()
        open(id: "home")
        NSApp.activate(ignoringOtherApps: true)
      }
      Divider()
      Button("quit.") { NSApp.terminate(nil) }
    }
  }
#endif

// Loudness history on its own steady clock, so the waveform flows evenly
// however unevenly the microphone reports its level.
private final class Waveform {
  static let step = 0.07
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
    // Rise quickly with speech and fall gently after it.
    let target = min(1, max(0, level))
    envelope += (target - envelope) * Float(1 - exp(-delta / (target > envelope ? 0.04 : 0.15)))
    elapsed += delta
    while elapsed >= Self.step {
      elapsed -= Self.step
      samples.removeFirst()
      samples.append(envelope)
    }
    guard flowing else { return samples }
    // Blend each bar towards its neighbour until the next shift.
    let phase = Float(elapsed / Self.step)
    return samples.indices.map { i in
      let next = i + 1 < samples.count ? samples[i + 1] : envelope
      return samples[i] + (next - samples[i]) * phase
    }
  }
}

struct Meter: View {
  private let level: @MainActor () -> Float
  private let bars: Int
  private let amplitude: CGFloat
  @State private var wave = Waveform()
  @Environment(\.accessibilityReduceMotion) private var reduced
  // `level` is read on every frame, so a live source moves the bars between publishes.
  init(
    level: @autoclosure @escaping @MainActor () -> Float, bars: Int = 12, amplitude: CGFloat = 18
  ) {
    self.level = level
    self.bars = bars
    self.amplitude = amplitude
  }
  var body: some View {
    TimelineView(.animation(minimumInterval: reduced ? Waveform.step : nil)) { timeline in
      let heights = wave.heights(at: timeline.date, level: level(), bars: bars, flowing: !reduced)
      HStack(spacing: 3) {
        ForEach(heights.indices, id: \.self) { i in
          Capsule().frame(width: 3, height: 3 + CGFloat(heights[i]) * amplitude)
            .opacity(0.3 + 0.7 * Double(i + 1) / Double(bars))
        }
      }
    }
    .frame(height: amplitude + 4)
    .fixedSize()
    .accessibilityHidden(true)
  }
}

#if os(iOS)
  struct Capture: View {
    @EnvironmentObject private var s: Studio
    @Environment(\.scenePhase) private var phase
    @AppStorage("sendToMac") private var remote = false
    @State private var editing: Entry?
    @State private var permission = AVCaptureDevice.authorizationStatus(for: .audio)
    let open: (SectionID) -> Void

    private var occupied: Bool { s.active != nil || s.busy || s.comparisonID != nil }

    var body: some View {
      VStack(spacing: 0) {
        PhoneHeader(
          title: "dictation.", open: open, subtitle: { macStatus }, trailing: { keyboardButton })
        GeometryReader { proxy in
          let wide = proxy.size.width >= 620
          ScrollViewReader { scroll in
            ScrollView {
              Group {
                if wide {
                  // Two-column split aligns cleanly across the iPhone Duo fold and fills iPad.
                  HStack(alignment: .top, spacing: 24) {
                    VStack(spacing: 16) {
                      recorder.id("recorder")
                      armedCard
                    }
                    .frame(maxWidth: .infinity)
                    recent
                      .frame(maxWidth: .infinity)
                  }
                  .frame(maxWidth: 1040)
                } else {
                  VStack(spacing: 16) {
                    recorder.id("recorder")
                    armedCard
                    recent
                  }
                  .frame(maxWidth: 590)
                }
              }
              .padding(.horizontal, wide ? 24 : PhoneTheme.inset).padding(.vertical, 8)
              .frame(maxWidth: .infinity)
            }
            .onChange(of: s.active) { _, mode in
              if mode != nil { scroll.scrollTo("recorder", anchor: .top) }
            }
          }
        }
      }
      .background(PhoneTheme.paper)
      .tint(.primary)
      .sheet(item: $editing) { entry in Correction(entry: entry) }
      .onChange(of: phase) { _, _ in permission = AVCaptureDevice.authorizationStatus(for: .audio) }
      .onChange(of: s.busy) { _, _ in permission = AVCaptureDevice.authorizationStatus(for: .audio) }
      .task(id: "\(phase == .active)-\(s.db.host)") {
        guard phase == .active else { return }
        while !Task.isCancelled {
          await s.refreshMacConnection()
          do { try await Task.sleep(for: .seconds(15)) } catch { break }
        }
      }
    }

    @ViewBuilder private var armedCard: some View {
      if let expiry = s.armedUntil, !occupied {
        DisclosureGroup {
          KeyboardWindow().padding(.top, 10)
        } label: {
          Label {
            if s.alwaysReady {
              Text("keyboard mic on until stopped.")
            } else {
              Text("keyboard mic closes in \(expiry, style: .timer).").monospacedDigit()
            }
          } icon: {
            Image(systemName: "keyboard")
          }
          .font(.subheadline)
        }
        .padding(PhoneTheme.inset)
        .background(PhoneTheme.card, in: RoundedRectangle(cornerRadius: PhoneTheme.radius))
        Button("turn off keyboard mic.") { s.cancel() }
          .buttonStyle(.bordered)
      }
    }

    private var macStatus: some View {
      let (dot, label): (Color?, String) = switch s.macConnection {
      case .connected: (.green, "mac connected.")
      case .disconnected: (.orange, "mac not connected.")
      case .checking: (.secondary, "checking mac…")
      case .unpaired: (nil, "mac not paired.")
      }
      return Button {
        if case .unpaired = s.macConnection {
          open(.settings)
        } else {
          Task { await s.refreshMacConnection(reportError: true) }
        }
      } label: {
        HStack(spacing: 5) {
          if let dot {
            Circle().fill(dot).frame(width: 6, height: 6)
          }
          Text(label)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(label)
      .accessibilityHint(
        s.macConnection == .unpaired ? "open settings to pair your mac." : "check mac connection.")
    }

    private var keyboardButton: some View {
      let ready = s.armedUntil != nil
      return Button {
        if ready { s.cancel() } else { s.keyboardRequested = true }
      } label: {
        if ready {
          Image(systemName: "keyboard")
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(PhoneTheme.card).frame(width: 44, height: 44)
            .background(Color.primary, in: Circle())
            .overlay(alignment: .bottomTrailing) {
              Image(systemName: "checkmark.circle.fill").font(.caption.bold())
                .background(PhoneTheme.card, in: Circle())
            }
        } else {
          RoundIcon(symbol: "keyboard")
        }
      }
      .accessibilityLabel(ready ? "end keyboard mic session." : "enable keyboard mic.")
      .accessibilityValue(ready ? "on." : "off.")
      .contextMenu { KeyboardDuration() }
      .disabled(occupied)
    }

    private var recorder: some View {
      VStack(spacing: 16) {
        if let mode = s.active {
          Text(mode.rawValue.lowercased() + ".").font(.subheadline.weight(.medium))
          Meter(level: s.micLevel, bars: 24, amplitude: 32)
          Text(s.started, style: .timer).font(.largeTitle.monospacedDigit()).fixedSize()
        } else {
          DictationStats(activity: s.activity)
        }
        recordAction
        if s.active != nil || s.checkingMac {
          Button("cancel.") { s.cancel() }.frame(minHeight: 44)
        } else {
          options.disabled(occupied)
          if s.language == .automatic, s.needsPreparation, !s.busy {
            VStack(spacing: 4) {
              Text(SpeechLanguagePicker.automaticInfo)
              Text(SpeechLanguagePicker.automaticSetup)
            }.font(.footnote).foregroundStyle(.secondary)
          }
          if remote {
            Text("place your cursor in a mac text field before recording.")
              .font(.footnote).foregroundStyle(.secondary)
          }
        }
      }
      .multilineTextAlignment(.center)
      .padding(.horizontal, PhoneTheme.inset).padding(.top, 24).padding(.bottom, 12)
      .background(PhoneTheme.wash, in: RoundedRectangle(cornerRadius: PhoneTheme.radius))
    }

    @ViewBuilder private var recordAction: some View {
      if s.busy {
        HStack {
          ProgressView().tint(.primary)
          Text(s.status).font(.headline)
        }.frame(minHeight: 56)
      } else if let mode = s.active {
        action(mode == .remote ? "stop and send." : "finish dictation.", icon: "stop.fill") {
          Task { await s.toggle(mode) }
        }
      } else if permission == .denied {
        action("allow microphone access.", icon: "mic.slash") {
          if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
          }
        }
      } else if permission != .authorized || s.needsPreparation {
        action("prepare offline speech.", icon: "arrow.down.circle") {
          Task { await s.prepare() }
        }
      } else if remote && (s.db.host.isEmpty || Key.read() == nil) {
        action("pair your mac.", icon: "link") { open(.settings) }
      } else {
        action(remote ? "dictate to mac." : "dictate a note.", icon: "mic.fill") {
          let mode: Studio.Mode = remote ? .remote : .note
          Task { await s.toggle(mode) }
        }
      }
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
      Button(action: perform) {
        Label(title, systemImage: icon).font(.headline)
          .padding(.horizontal, 14).padding(.vertical, 8)
          .frame(maxWidth: .infinity, minHeight: 56)
          .foregroundStyle(PhoneTheme.card).background(Color.primary, in: Capsule())
      }.buttonStyle(.plain)
    }

    private var options: some View {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 18) { menus }.fixedSize(horizontal: true, vertical: false)
        HStack(spacing: 12) { menus }
          .labelStyle(.titleOnly).fixedSize(horizontal: true, vertical: false)
        VStack(spacing: 0) { menus }
      }
      .font(.subheadline.weight(.medium)).buttonStyle(.plain)
    }

    @ViewBuilder private var menus: some View {
      Menu {
        Picker("destination.", selection: $remote) {
          Label("scratchpad.", systemImage: "note.text").tag(false)
          Label("send to mac.", systemImage: "desktopcomputer").tag(true)
        }
      } label: {
        option(remote ? "send to mac." : "scratchpad.", icon: remote ? "desktopcomputer" : "note.text")
      }
      .accessibilityLabel(remote ? "destination, send to mac." : "destination, scratchpad.")
      if s.language.allowsEnglishStyle {
        Menu {
          if s.language == .automatic { Text("styles apply only to english.") }
          Picker("style.", selection: $s.db.style) {
            ForEach(Style.allCases, id: \.self) { Text($0.label).tag($0) }
          }
        } label: {
          option(s.db.style.label, icon: "textformat")
        }
        .accessibilityLabel(
          s.language == .automatic ? "english style, \(s.db.style.label)" : "style, \(s.db.style.label)")
      }
      Menu {
        SpeechLanguagePicker()
      } label: {
        option(s.language == .english ? s.language.code + "." : s.language.label, icon: "globe")
      }
      .accessibilityLabel("spoken language, \(s.language.label)")
    }

    private func option(_ title: String, icon: String) -> some View {
      HStack(spacing: 6) {
        Label(title, systemImage: icon)
        Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
      }.frame(minHeight: 44).contentShape(Rectangle())
    }

    private var recent: some View {
      let entries = s.db.history.prefix(4)
      let today = entries.last.map { Calendar.current.isDateInToday($0.date) } ?? false
      return VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(today ? "today." : "recent.").font(.headline).accessibilityAddTraits(.isHeader)
          Spacer()
          Button { open(.history) } label: {
            HStack(spacing: 4) {
              Text("history.")
              Image(systemName: "chevron.right").font(.caption2.bold())
            }
            .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
          }.buttonStyle(.plain)
        }.padding(.horizontal, 4)
        VStack(alignment: .leading, spacing: 0) {
          if entries.isEmpty {
            Label("your dictations will appear here.", systemImage: "text.quote")
              .font(.callout).foregroundStyle(.secondary).padding(.vertical, 20)
          } else {
            ForEach(entries) { entry in
              if entry.id != entries.first?.id { Divider() }
              DictationRow(entry: entry, open: open) { editing = entry }
            }
          }
        }
        .padding(.horizontal, PhoneTheme.inset).frame(maxWidth: .infinity, alignment: .leading)
        .background(PhoneTheme.card, in: RoundedRectangle(cornerRadius: PhoneTheme.radius))
        if entries.isEmpty && s.armedUntil == nil {
          Label("to dictate in another app, tap the keyboard icon above.", systemImage: "keyboard")
            .font(.footnote).foregroundStyle(.secondary).padding(6)
        }
      }
    }
  }

  private struct DictationStats: View {
    let activity: ActivitySummary
    @State private var page: Int? = 0

    private var observation: String {
      if activity.recordings == 0 { return "one thought is a good place to start." }
      if activity.streak > 1 { return "you’ve dictated \(activity.streak) days in a row." }
      if activity.recordings == 1 { return "your first dictation is in the books." }
      let count = activity.wordCount / activity.recordings
      return "you average \(count.formatted()) \(count == 1 ? "word" : "words") per dictation."
    }

    var body: some View {
      let pages = activity.recordings == 0 ? 1 : (activity.wordsPerMinute == nil ? 2 : 3)
      VStack(spacing: 16) {
        ScrollView(.horizontal) {
          HStack(spacing: 0) {
            stat(activity.wordCount, activity.wordCount == 1 ? "word." : "words.", observation)
              .id(0)
            if activity.recordings > 0 {
              let total = activity.week.reduce(0) { $0 + $1.words }
              stat(
                activity.recordings, activity.recordings == 1 ? "dictation." : "dictations.",
                "\(total.formatted()) \(total == 1 ? "word" : "words") in the last seven days."
              ).id(1)
              if let pace = activity.wordsPerMinute {
                stat(pace, "wpm.", "your average pace in timed dictations.").id(2)
              }
            }
          }.scrollTargetLayout()
        }
        .scrollIndicators(.hidden).scrollTargetBehavior(.paging).scrollPosition(id: $page)
        if pages > 1 {
          HStack(spacing: 6) {
            ForEach(0..<pages, id: \.self) { index in
              Circle().frame(width: 6, height: 6).opacity(index == (page ?? 0) ? 1 : 0.2)
            }
          }.accessibilityHidden(true)
        }
      }
    }

    private func stat(_ number: Int, _ unit: String, _ detail: String) -> some View {
      VStack(spacing: 6) {
        Text("\(number.formatted()) \(unit)")
          .font(.system(size: 50, weight: .medium, design: .serif)).tracking(-1.5)
          .lineLimit(1).minimumScaleFactor(0.5)
        Text(detail).font(.subheadline).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .containerRelativeFrame(.horizontal).accessibilityElement(children: .combine)
    }
  }

  private struct DictationRow: View {
    let entry: Entry
    let open: (SectionID) -> Void
    let correct: () -> Void
    @State private var expanded = false
    @State private var original = false
    private var text: String { original ? entry.raw : entry.text }

    var body: some View {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Button { expanded.toggle() } label: {
            HStack {
              Text(entry.date, format: .dateTime.hour().minute())
              if !Calendar.current.isDateInToday(entry.date) {
                Text(entry.date, format: .dateTime.month(.abbreviated).day())
              }
              Spacer()
              Image(systemName: expanded ? "chevron.up" : "chevron.down")
            }
            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            .frame(minHeight: 44).contentShape(Rectangle())
          }
          .buttonStyle(.plain).accessibilityHint(expanded ? "hide details." : "show details.")
          CopyText(text: text).labelStyle(.iconOnly).frame(width: 44, height: 44)
        }
        if expanded {
          Text(text).textSelection(.enabled).lineSpacing(3)
          if let engine = entry.cleanupEngine {
            #if APP_STORE
              Label(CleanupEngine.label(engine) + ".", systemImage: "text.badge.checkmark")
                .font(.footnote).foregroundStyle(.secondary)
            #else
              if engine == "Rules (model unavailable)" {
                Button("basic cleanup · check model.", systemImage: "exclamationmark.circle") {
                  open(.settings)
                }.font(.footnote)
              } else {
                Label(CleanupEngine.label(engine) + ".", systemImage: "text.badge.checkmark")
                  .font(.footnote).foregroundStyle(.secondary)
              }
            #endif
          }
          HStack {
            Button("correct.", systemImage: "pencil", action: correct)
            Spacer()
            if entry.raw != entry.text {
              Button(original ? "show cleaned." : "show original.") { original.toggle() }
            }
          }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
        } else {
          Button { expanded = true } label: {
            Text(text).lineLimit(3).lineSpacing(3).multilineTextAlignment(.leading)
              .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityHint("show details.")
        }
        if entry.pending {
          Button("pending delivery. review.", systemImage: "clock.arrow.circlepath") {
            open(.history)
          }.font(.footnote.weight(.medium))
        }
      }.padding(.bottom, PhoneTheme.inset)
    }
  }
#endif

struct CopyText: View {
  let text: String
  @State private var copied = false
  var body: some View {
    Button(copied ? "copied." : "copy.", systemImage: copied ? "checkmark" : "doc.on.doc") {
      copied = true
      #if os(iOS)
        UIPasteboard.general.string = text
      #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
      #endif
    }.buttonStyle(.borderless).task(id: copied) {
      guard copied else { return }
      try? await Task.sleep(for: .milliseconds(1400))
      if !Task.isCancelled { copied = false }
    }
  }
}

struct History: View {
  @EnvironmentObject var s: Studio
  @State var query = ""
  @State var selected: Entry?
  var body: some View {
    NavigationStack {
      List(s.db.history.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) })
      { item in
        VStack(alignment: .leading, spacing: 8) {
          Text(item.date.formatted()).font(.caption).foregroundStyle(.secondary)
          Text(item.text).textSelection(.enabled)
          DisclosureGroup("original.") { Text(item.raw).textSelection(.enabled) }
          HStack {
            CopyText(text: item.text)
            Button("correct.") { selected = item }
            #if os(iOS)
              if item.pending {
                Button("retry mac.") {
                  Task {
                    do { try await s.deliver(item, to: s.db.host, retry: true) } catch {
                      s.status = error.localizedDescription
                    }
                  }
                }
              }
            #endif
            Spacer()
            Button(role: .destructive) {
              s.db.history.removeAll { $0.id == item.id }
            } label: {
              Image(systemName: "trash")
            }.accessibilityLabel("delete.")
          }.buttonStyle(.borderless)
        }.padding(.vertical, 6)
      }.navigationTitle("history.").searchable(text: $query, prompt: "search.")
        .sheet(item: $selected) { entry in Correction(entry: entry) }
    }
  }
}
struct Correction: View {
  @EnvironmentObject var s: Studio
  @Environment(\.dismiss) var dismiss
  @State var entry: Entry
  @State private var remember = false
  @State private var scope: Style?
  private var pronunciation: Term? {
    Library.pronunciation(before: entry.raw, after: entry.text)
  }
  var body: some View {
    VStack {
      Text("approve a personal example.").font(.headline)
      Text(entry.raw).lineLimit(4)
      TextEditor(text: $entry.text)
        .onChange(of: entry.text) { _, _ in remember = false }
      if let alias = pronunciation, let spelling = alias.replacement {
        Toggle("remember “\(alias.phrase)” as “\(spelling)”.", isOn: $remember)
        if remember { TermScope(scope: $scope) }
      } else if let original = s.db.history.first(where: { $0.id == entry.id }),
        let term = Library.suggestion(before: original.text, after: entry.text),
        !s.db.terms.contains(where: { $0.phrase == term })
      {
        Button("add ‘\(term)’ to vocabulary.") {
          s.db.terms.insert(Term(phrase: term, enabled: true), at: 0)
        }
      }
      HStack {
        Button("cancel.") { dismiss() }
        Button("save and learn.") {
          if remember, var alias = pronunciation {
            alias.scope = scope
            alias.enabled = true
            s.db.terms.insert(alias, at: 0)
          }
          let example = Example(raw: entry.raw, cleaned: entry.text, approved: true, personal: true)
          if !s.db.examples.contains(where: { $0.holdout && $0.key == example.key }) {
            s.db.examples.removeAll { $0.key == example.key }
            s.db.examples.insert(example, at: 0)
          }
          if let i = s.db.history.firstIndex(where: { $0.id == entry.id }) {
            let before = s.db.history[i].text
            if before != entry.text {
              s.db.history[i].correctedWord =
                Library.suggestion(before: before, after: entry.text)
                ?? Library.pronunciation(before: before, after: entry.text)?.replacement
            }
            s.db.history[i].text = entry.text
          }
          dismiss()
        }.disabled(entry.text.isEmpty)
      }
      if s.db.cleanup == .openWhispr {
        #if APP_STORE && os(iOS)
          Text("saved examples guide apple intelligence on this iphone. they aren’t sent to your mac.")
            .font(.caption).foregroundStyle(.secondary)
        #else
          Text(
            "openwhispr uses vocabulary and pronunciations. saved examples are available for apple intelligence."
          ).font(.caption).foregroundStyle(.secondary)
        #endif
      }
    }.padding().frame(minWidth: 300, minHeight: 320)
      .onAppear {
        let style = entry.dictatedStyle ?? s.db.style
        scope = style == .verbatim ? nil : style
      }
  }
}
