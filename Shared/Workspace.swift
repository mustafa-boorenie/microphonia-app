import AVFoundation
import Combine
import SwiftUI

#if os(macOS)
  import AppKit
  import ApplicationServices
  import LocalLLM
#endif

enum SectionID: String, CaseIterable, Identifiable {
  case dictate = "home."
  case notes = "scratchpad."
  case insights = "insights."
  case history = "history."
  case learn = "learn."
  case settings = "settings."
  var id: Self { self }
  var symbol: String {
    switch self {
    case .dictate: return "square.grid.2x2"
    case .notes: return "note.text"
    case .insights: return "chart.bar"
    case .history: return "clock"
    case .learn: return "text.book.closed"
    case .settings: return "gearshape"
    }
  }
}

extension View {
  func surface(radius: CGFloat = 16) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    return background(Color.primary.opacity(0.033), in: shape)
      .overlay(shape.strokeBorder(Color.primary.opacity(0.09)))
  }
}

struct Home: View {
  @EnvironmentObject private var s: Studio
  @Environment(\.scenePhase) private var phase
  @AppStorage("appearance") private var theme = "Dark"
  @Environment(\.colorScheme) private var scheme
  #if os(macOS)
    @Environment(\.openWindow) private var open
    @AppStorage("wideRail") private var wideRail = false
  #else
    @State private var panel: SectionID?
  #endif
  var body: some View {
    content
      .onAppear {
        s.refreshActivity()
        #if os(macOS)
          let action = open
          s.openHome = { action(id: "home") }
        #endif
      }
      .onChange(of: phase) { _, next in if next == .active { s.refreshActivity() } }
      .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
        s.refreshActivity()
      }
      #if os(macOS)
        .sheet(isPresented: $s.guiding) { SetupGuide().environmentObject(s) }
      #endif
      .preferredColorScheme(theme == "System" ? nil : theme == "Dark" ? .dark : .light)
      #if os(macOS)
        .tint(scheme == .dark ? Color(red: 0.76, green: 0.66, blue: 0.99) : Color.indigo)
      #else
        .tint(.primary)
      #endif
  }

  @ViewBuilder private var content: some View {
    #if os(macOS)
      VStack(spacing: 0) {
        HStack(spacing: 18) {
          Button {
            wideRail.toggle()
          } label: {
            Image(systemName: "sidebar.left")
          }
          .help("show or hide navigation labels.").accessibilityLabel("toggle navigation labels.")
          Spacer()
          if s.busy {
            ProgressView().controlSize(.small)
          }
          if s.active != nil {
            Button {
              if let mode = s.active { Task { await s.toggle(mode) } }
            } label: {
              Label("finish recording.", systemImage: "stop.circle.fill").foregroundStyle(.orange)
            }
          } else if s.status != "ready." {
            Text(s.status).lineLimit(1).font(.callout).foregroundStyle(.secondary)
              .textSelection(.enabled).help(s.status)
          }
          Button {
            theme = scheme == .dark ? "Light" : "Dark"
          } label: {
            Image(systemName: scheme == .dark ? "sun.max" : "moon")
          }.help("switch appearance.").accessibilityLabel("switch appearance.")
          Button {
            s.section = .insights
          } label: {
            Image(systemName: "person.crop.circle")
          }
          .help("your voice profile.").accessibilityLabel("your voice profile.")
        }
        .buttonStyle(.plain).font(.system(size: 15)).padding(.leading, 82).padding(.trailing, 22)
        .frame(height: 42).background(WindowDragGestureArea())
        HStack(spacing: 0) {
          rail
          Group {
            switch s.section {
            case .dictate: Overview()
            case .notes: Notebook()
            case .history: History()
            case .insights: Insights()
            case .learn: Personal()
            case .settings: SettingsView()
            }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(scheme == .dark ? Color(white: 0.103) : Color(white: 0.995))
          .clipShape(RoundedRectangle(cornerRadius: 20))
          .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(0.10)))
        }
        .padding(.bottom, 10).padding(.trailing, 10)
      }.background(scheme == .dark ? Color(white: 0.133) : Color(white: 0.955))
    #else
      TabView(selection: $s.section) {
        PhoneNotetaker(open: { panel = $0 })
          .tabItem { Label("notetaker.", systemImage: "waveform") }.tag(SectionID.history)
        Capture(open: { panel = $0 })
          .tabItem { Label("dictation.", systemImage: "mic") }.tag(SectionID.dictate)
        PhoneVoice(open: { panel = $0 })
          .tabItem { Label("my voice.", systemImage: "person.crop.circle") }.tag(SectionID.insights)
        Notebook(open: { panel = $0 })
          .tabItem { Label("scratchpad.", systemImage: "note.text") }.tag(SectionID.notes)
      }
      .sheet(item: $panel) { page in
        Group {
          if page == .history {
            History()
          } else if page == .learn {
            Personal()
          } else {
            NavigationStack {
              if page == .insights {
                Insights().navigationTitle("insights.").navigationBarTitleDisplayMode(.inline)
              } else {
                SettingsView().navigationTitle("settings.").navigationBarTitleDisplayMode(.inline)
              }
            }
          }
        }
        .safeAreaInset(edge: .bottom) {
          if s.active != nil && s.active != .comparison {
            Button("back to recording.", systemImage: "waveform") {
              panel = nil
              s.section = .dictate
            }
            .buttonStyle(.bordered).padding(.bottom, 8)
          } else {
            StatusLine().padding(.bottom, 6)
          }
        }
        .tint(.primary)
        .presentationBackground(PhoneTheme.paper)
        .presentationDragIndicator(.visible)
      }
    #endif
  }

  #if os(macOS)
    private var rail: some View {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 9) {
          Image(systemName: "waveform").font(.system(size: 21, weight: .bold)).frame(width: 36)
          if wideRail { Text("microphonia.").font(.headline) }
        }.padding(.vertical, 16)
        ForEach(SectionID.allCases, id: \.self) { item in
          if item == .settings {
            Spacer()
            Divider().padding(.vertical, 6)
          }
          Button {
            if item == .settings { s.showSettings() } else { s.section = item }
          } label: {
            HStack(spacing: 8) {
              Image(systemName: item.symbol).font(.system(size: 16, weight: .medium)).frame(
                width: 36, height: 36)
              if wideRail {
                Text(item.rawValue).fontWeight(.medium)
                Spacer()
              }
            }.contentShape(Rectangle()).background(
              Color.primary.opacity(s.section == item ? 0.095 : 0),
              in: RoundedRectangle(cornerRadius: 9))
          }.buttonStyle(.plain).help(item.rawValue).accessibilityLabel(item.rawValue)
            .accessibilityAddTraits(s.section == item ? .isSelected : [])
        }
      }.frame(width: wideRail ? 146 : 36).padding(.horizontal, 12).padding(.bottom, 12)
    }
  #endif
}

#if os(iOS)
  enum PhoneTheme {
    static let inset: CGFloat = 16
    static let radius: CGFloat = 18
    static let paper = gray(light: 0.962, dark: 0.055)
    static let card = gray(light: 1, dark: 0.12)
    static let wash = gray(light: 0.91, dark: 0.18)

    private static func gray(light: CGFloat, dark: CGFloat) -> Color {
      Color(uiColor: UIColor { traits in
        UIColor(white: traits.userInterfaceStyle == .dark ? dark : light, alpha: 1)
      })
    }
  }

  struct RoundIcon: View {
    let symbol: String
    var body: some View {
      Image(systemName: symbol).font(.system(size: 17, weight: .medium))
        .foregroundStyle(Color.primary)
        .frame(width: 44, height: 44)
        .background(PhoneTheme.card, in: Circle())
        .contentShape(Circle())
    }
  }

  // What the app last did, shown when it is worth reading.
  struct StatusLine: View {
    @EnvironmentObject private var s: Studio
    private static let tailscaleURL = URL(string: "tailscale://")!
    var body: some View {
      if s.status != "ready." && (!s.busy || s.section != .dictate) && s.active == nil {
        if TailnetFailure.suggestsTailscaleApp(for: s.status),
          UIApplication.shared.canOpenURL(Self.tailscaleURL)
        {
          Button {
            UIApplication.shared.open(Self.tailscaleURL)
          } label: {
            Text(s.status + " tap to open tailscale.")
              .font(.caption).foregroundStyle(.secondary)
              .multilineTextAlignment(.center).padding(.horizontal)
          }
          .buttonStyle(.plain)
        } else {
          Text(s.status).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            .multilineTextAlignment(.center).padding(.horizontal)
        }
      }
    }
  }

  struct PhoneHeader<Subtitle: View, Trailing: View>: View {
    @EnvironmentObject private var s: Studio
    let title: String
    let open: (SectionID) -> Void
    var oldestFirst: Binding<Bool>? = nil
    @ViewBuilder var subtitle: Subtitle
    @ViewBuilder var trailing: Trailing

    init(
      title: String, open: @escaping (SectionID) -> Void, oldestFirst: Binding<Bool>? = nil,
      @ViewBuilder subtitle: () -> Subtitle, @ViewBuilder trailing: () -> Trailing
    ) {
      self.title = title
      self.open = open
      self.oldestFirst = oldestFirst
      self.subtitle = subtitle()
      self.trailing = trailing()
    }

    var body: some View {
      VStack(spacing: 6) {
        ZStack {
          VStack(spacing: 2) {
            Text(title).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.65)
              .accessibilityAddTraits(.isHeader)
            subtitle
          }
          .padding(.horizontal, oldestFirst == nil ? 52 : 96)
          HStack(spacing: 8) {
            Menu {
              if let oldestFirst {
                Picker("sort by date modified.", selection: oldestFirst) {
                  Text("newest first.").tag(false)
                  Text("oldest first.").tag(true)
                }
                Divider()
              }
              Button("history.", systemImage: "clock") { open(.history) }
              Button("insights.", systemImage: "chart.bar") { open(.insights) }
              Button("personalization.", systemImage: "text.book.closed") { open(.learn) }
              Divider()
              Button("settings.", systemImage: "gearshape") { open(.settings) }
            } label: {
              RoundIcon(symbol: "line.3.horizontal")
            }
            .accessibilityLabel("menu.")
            Spacer()
            trailing
          }
          .buttonStyle(.plain)
        }
        if s.active != nil && s.section != .dictate && !(s.section == .history && s.active == .note) {
          Button("back to recording.", systemImage: "waveform") { s.section = .dictate }
            .font(.subheadline.weight(.medium)).buttonStyle(.bordered)
        }
        StatusLine()
      }
      .padding(.horizontal, PhoneTheme.inset).padding(.vertical, 8)
      .background(PhoneTheme.paper)
    }
  }

  extension PhoneHeader where Subtitle == EmptyView {
    init(
      title: String, open: @escaping (SectionID) -> Void, oldestFirst: Binding<Bool>? = nil,
      @ViewBuilder trailing: () -> Trailing
    ) {
      self.init(
        title: title, open: open, oldestFirst: oldestFirst, subtitle: { EmptyView() },
        trailing: trailing)
    }
  }
#endif

#if os(macOS)
  private struct WindowDragGestureArea: NSViewRepresentable {
    final class DragArea: NSView {
      override var mouseDownCanMoveWindow: Bool { true }
    }
    func makeNSView(context: Context) -> DragArea { DragArea() }
    func updateNSView(_ nsView: DragArea, context: Context) {}
  }

  private struct Overview: View {
    @EnvironmentObject private var s: Studio
    @ObservedObject private var keys = Shortcuts.shared
    @Environment(\.scenePhase) private var phase
    @AppStorage("displayName") private var preferredName = ""
    @AppStorage("hiddenTip") private var hiddenTip = ""
    @State private var mic = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var access = AXIsProcessTrusted()
    @State private var installed = ModelStore.installed
    private var name: String {
      let first = preferredName.trimmingCharacters(in: .whitespacesAndNewlines)
      return first.isEmpty
        ? (NSFullUserName().split(separator: " ").first.map(String.init) ?? "") : first
    }
    private var tip: (title: String, caption: String, action: String, id: String) {
      if mic != .authorized || s.needsPreparation {
        return (
          "start with your voice.", "prepare speech on this mac and record your first note.",
          "set up speech.", "mic"
        )
      }
      if !access {
        return (
          "dictate into any text field.",
          "allow accessibility access to insert words at the cursor.", "allow access.", "access"
        )
      }
      if s.db.cleanup == .openWhispr && !installed {
        return (
          "clean up as you speak.", "get openwhispr for private, on-device text cleanup.",
          "set up cleanup.", "model"
        )
      }
      if s.db.history.count < 3 {
        return (
          "speak where you type.",
          "hold \(keys.hold.name) to talk, or double-tap to keep recording.", "show me how.", "first"
        )
      }
      if s.db.terms.allSatisfy({ !$0.enabled }) {
        return (
          "make it sound like you.",
          "teach microphonia your names, abbreviations and technical terms.", "add a word.", "learn"
        )
      }
      return (
        "your voice, your shortcuts.",
        "press \(keys.toggle.name) to start and stop dictation hands-free.", "edit shortcuts.",
        "keys"
      )
    }
    private func update() {
      mic = AVCaptureDevice.authorizationStatus(for: .audio)
      access = AXIsProcessTrusted()
      installed = ModelStore.installed
    }
    var body: some View {
      GeometryReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 24) {
            Text(
              (s.db.history.isEmpty ? "welcome" : "welcome back")
                + (name.isEmpty ? "." : ", \(name).")
            )
            .font(.system(size: 25, weight: .semibold, design: .rounded)).lineLimit(1)
            HStack(alignment: .top, spacing: 20) {
              VStack(alignment: .leading, spacing: 18) {
                if hiddenTip != tip.id { banner }
                recorder
                if proxy.size.width < 785 { summary }
                RecentDictations()
              }.frame(maxWidth: .infinity)
              if proxy.size.width >= 785 { summary.frame(width: 237) }
            }
          }.padding(.horizontal, proxy.size.width > 900 ? 55 : 28).padding(.vertical, 38)
            .frame(maxWidth: 1050, alignment: .leading).frame(maxWidth: .infinity)
        }
      }.onAppear(perform: update)
        .onChange(of: phase) { _, _ in update() }
        .onChange(of: s.busy) { _, busy in if !busy { update() } }
        .onChange(of: s.guiding) { _, _ in update() }
    }
    private var banner: some View {
      VStack(alignment: .leading, spacing: 7) {
        Text(tip.title).font(.system(size: 24, design: .serif)).fixedSize(
          horizontal: false, vertical: true)
        Text(tip.caption).font(.callout).foregroundStyle(.white.opacity(0.88)).lineSpacing(2)
          .frame(maxWidth: 330, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        Button {
          switch tip.id {
          case "mic": prepare()
          case "access": s.showSetup()
          case "model": s.showSettings(.speech)
          case "learn": s.section = .learn
          case "keys": s.showSettings()
          default: s.showSetup()
          }
        } label: {
          Text(tip.action).font(.callout.weight(.semibold)).padding(.horizontal, 14).padding(
            .vertical, 8
          )
          .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).padding(.top, 4).disabled(s.busy || s.active != nil)
      }
      .padding(.leading, 22).padding(.trailing, 90).padding(.vertical, 20).frame(
        maxWidth: .infinity, alignment: .leading
      )
      .background {
        GeometryReader { frame in
          Image("voice-banner").resizable().scaledToFill()
            .frame(width: frame.size.width, height: frame.size.height, alignment: .trailing)
            .clipped()
            .overlay(
              LinearGradient(
                colors: [.black.opacity(0.36), .black.opacity(0.32), .clear], startPoint: .leading,
                endPoint: .trailing))
        }
      }.clipShape(RoundedRectangle(cornerRadius: 16))
      .overlay(alignment: .topTrailing) {
        Button {
          hiddenTip = tip.id
        } label: {
          Image(systemName: "xmark").frame(width: 24, height: 24).background(
            .black.opacity(0.3), in: Circle())
        }.buttonStyle(.plain).accessibilityLabel("dismiss tip.").padding(9)
      }.foregroundStyle(.white)
    }
    private func prepare() {
      if mic == .denied || mic == .restricted {
        if let url = URL(
          string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        {
          NSWorkspace.shared.open(url)
        }
      } else {
        Task { await s.prepare() }
      }
    }
    private var recorder: some View {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Menu {
            Picker("style.", selection: $s.db.style) {
              ForEach(Style.allCases, id: \.self) { Text($0.label).tag($0) }
            }
          } label: {
            Label(s.db.style.label, systemImage: "textformat")
          }.fixedSize()
            .disabled(s.active != nil || s.busy)
          Spacer()
          Button {
            if let mode = s.active {
              Task { await s.toggle(mode) }
            } else if mic != .authorized || s.needsPreparation {
              prepare()
            } else {
              Task { await s.toggle(.note) }
            }
          } label: {
            Label(
              s.active == nil
                ? (mic != .authorized || s.needsPreparation ? "prepare speech." : "dictate a note.")
                : "finish.",
              systemImage: s.active == nil ? "mic" : "stop.fill"
            )
            .padding(.horizontal, 13).frame(height: 32)
            .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
          }.buttonStyle(.plain).disabled(s.busy || s.comparisonID != nil)
        }
        if s.active != nil {
          HStack {
            Meter(level: s.level, bars: 24, amplitude: 24).foregroundStyle(.orange)
            Text(s.started, style: .timer).monospacedDigit()
            Spacer()
            Button("cancel.") { s.cancel() }
          }
        } else if s.busy {
          HStack {
            ProgressView().controlSize(.small)
            Text(s.status)
          }
        } else {
          HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
              Text("dictate at the cursor.").font(.headline)
              Text(
                "hold \(keys.hold.name) to talk, double-tap to keep recording, or press \(keys.toggle.name) to toggle."
              )
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("change.") { s.showSettings() }.buttonStyle(.borderless)
              .accessibilityLabel("change dictation shortcuts.")
          }
          if !access && (tip.id != "access" || hiddenTip == "access") {
            Button("set up accessibility.") { s.showSetup() }.buttonStyle(.borderless)
          }
          if let last = s.lastCleanup, last.id == s.db.history.first?.id,
            last.engine.hasPrefix("Rules (")
          {
            Button("basic cleanup used · check model.", systemImage: "exclamationmark.circle") {
              s.showSettings(.speech)
            }
            .buttonStyle(.borderless).font(.callout).help(CleanupEngine.label(last.engine) + ".")
          }
        }
      }.padding(18).surface()
    }
    private var summary: some View {
      VStack(alignment: .leading, spacing: 16) {
        let activity = s.activity
        stat(activity.wordCount, "words dictated.")
        stat(activity.noteCount, "saved notes.")
        stat(activity.streak, "day streak.")
        Divider()
        Button {
          s.section = .insights
        } label: {
          VStack(alignment: .leading, spacing: 8) {
            HStack {
              Text("your voice profile.").font(.headline)
              Spacer()
              Image(systemName: "arrow.up.right")
            }
            Text(activity.profile).foregroundStyle(.secondary)
            ProgressView(value: Double(activity.wordCount % 1000), total: 1000)
            Text("\(1000 - activity.wordCount % 1000) words to the next milestone.").font(.caption)
              .foregroundStyle(.secondary)
          }.contentShape(Rectangle())
        }.buttonStyle(.plain)
      }.padding(20).surface()
    }
    private func stat(_ value: Int, _ title: String) -> some View {
      HStack(alignment: .firstTextBaseline, spacing: 7) {
        Text(value.formatted(.number.notation(.compactName))).font(
          .system(size: 27, design: .serif))
        Text(title).font(.body).foregroundStyle(.secondary)
      }
    }
  }
#endif

#if os(macOS)
  private struct RecentDictations: View {
    @EnvironmentObject private var s: Studio
    @State private var today = true
    @State private var searching = false
    @State private var search = ""
    @State private var editing: Entry?
    @State private var expanded: UUID?
    @State private var hovering: UUID?
    @FocusState private var focused: Bool
    private var results: [Entry] {
      Array(
        s.db.history.lazy.filter { entry in
          let inScope = Calendar.current.isDateInToday(entry.date) == today
          return search.isEmpty
            ? inScope
            : entry.text.localizedCaseInsensitiveContains(search)
              || entry.raw.localizedCaseInsensitiveContains(search)
        }.prefix(8))
    }
    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 12) {
          Text("dictations.").font(.system(size: 11, weight: .semibold)).tracking(1.2)
            .foregroundStyle(.secondary)
          Spacer()
          if searching {
            TextField("search all dictations.", text: $search).focused($focused).textFieldStyle(
              .roundedBorder
            )
            .onExitCommand {
              searching = false
              search = ""
            }
          } else {
            Picker("period.", selection: $today) {
              Text("today.").tag(true)
              Text("past.").tag(false)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 125)
          }
          Button {
            searching.toggle()
            focused = searching
            if !searching { search = "" }
          } label: {
            Image(systemName: searching ? "xmark" : "magnifyingglass").frame(width: 24, height: 26)
          }
          .buttonStyle(.plain).accessibilityLabel(searching ? "close search." : "search dictations.")
        }
        let entries = results
        if entries.isEmpty {
          VStack(spacing: 10) {
            Image(systemName: "waveform").font(.title2).foregroundStyle(.secondary)
            Text(
              !search.isEmpty
                ? "no matching dictations."
                : today ? "no dictations today." : "no earlier dictations."
            ).font(.headline)
            if search.isEmpty {
              Text(
                "record a note or dictate into another app. you can copy or correct the result here."
              )
              .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 310)
            }
          }.padding(28).frame(maxWidth: .infinity).surface()
        } else {
          VStack(spacing: 0) {
            ForEach(entries) { entry in
              if entry.id != entries.first?.id { Divider() }
              row(entry)
            }
          }.surface()
        }
        Button("view all history.") { s.section = .history }.buttonStyle(.borderless)
      }
      .sheet(item: $editing) { Correction(entry: $0).frame(minWidth: 475, minHeight: 380) }
    }
    private func row(_ entry: Entry) -> some View {
      let show = expanded == entry.id
      let highlight = hovering == entry.id || show
      return VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Button {
            expanded = show ? nil : entry.id
          } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
              Text(
                entry.date.formatted(
                  date: Calendar.current.isDateInToday(entry.date) ? .omitted : .abbreviated,
                  time: .shortened)
              )
              .font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(
                width: 68, alignment: .leading
              )
              .fixedSize(horizontal: false, vertical: true)
              Text(entry.text).lineLimit(show ? nil : 2).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }.contentShape(Rectangle())
          }.buttonStyle(.plain).help("show or hide the original transcript.")
          HStack(spacing: 10) {
            CopyText(text: entry.text).labelStyle(.iconOnly).help("copy text.")
            Button("correct.", systemImage: "pencil") { editing = entry }.labelStyle(.iconOnly)
              .buttonStyle(.plain).help("correct this dictation.")
          }.foregroundStyle(Color.primary.opacity(highlight ? 1 : 0.62))
        }
        if show {
          Divider()
          Text("original.").font(.caption.weight(.medium)).foregroundStyle(.secondary)
          Text(entry.raw).textSelection(.enabled).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
          let labels = [
            entry.destination.map(DictationMode.destinationLabel),
            entry.dictatedStyle?.rawValue.lowercased(),
            entry.cleanupEngine.map(CleanupEngine.label),
          ]
          .compactMap { $0 }
          if !labels.isEmpty {
            Text(labels.joined(separator: " · ") + ".").font(.caption).foregroundStyle(.secondary)
          }
        }
      }.padding(.vertical, 13).padding(.horizontal, 15)
        .background(Color.primary.opacity(highlight ? 0.035 : 0))
        .onHover { inside in
          if inside { hovering = entry.id } else if hovering == entry.id { hovering = nil }
        }
    }
  }
#endif
