import LocalLLM
import SwiftUI
import UniformTypeIdentifiers

struct SpeechLanguagePicker: View {
  @EnvironmentObject private var s: Studio

  static let automaticInfo = "auto detects english, spanish or arabic for each recording."
  static let automaticSetup = "detection is built in. setup only downloads missing apple speech files."

  var body: some View {
    Picker("spoken language.", selection: $s.language) {
      ForEach(SpeechLanguage.allCases, id: \.self) { Text($0.label).tag($0) }
    }
    .disabled(s.active != nil || s.busy || s.comparisonID != nil)
  }
}

private func validSpelling(_ value: String) -> Bool {
  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.count <= 80
    && !value.contains(where: \.isNewline)
}

#if os(iOS)
  private extension View {
    func phoneForm() -> some View {
      scrollContentBackground(.hidden).background(PhoneTheme.paper)
        .toolbar(.visible, for: .navigationBar).navigationBarTitleDisplayMode(.inline)
        .tint(.primary)
    }
  }

  struct PhoneVoice: View {
    @EnvironmentObject private var s: Studio
    @AppStorage("speakerFilterEnabled") private var speakerFilterEnabled = false
    @Environment(\.dynamicTypeSize) private var type
    let open: (SectionID) -> Void

    var body: some View {
      NavigationStack {
        VStack(spacing: 0) {
          PhoneHeader(title: "my voice.", open: open) { EmptyView() }
          GeometryReader { proxy in
            let wide = proxy.size.width >= 620
            let columns = wide
              ? [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)]
              : [GridItem(.flexible())]
            ScrollView {
              VStack(spacing: 14) {
                let snippets = s.db.terms.count(where: \.isSnippet)
                let words = s.db.terms.count - snippets
                LazyVGrid(columns: columns, spacing: 14) {
                  NavigationLink {
                    SpeakerSettings().phoneForm()
                  } label: {
                    card(.speaker, speakerFilterEnabled ? "on." : "off.",
                         "skip other voices when you dictate.")
                  }
                  NavigationLink {
                    VoiceTerms(snippets: false)
                  } label: {
                    card(.dictionary, words == 1 ? "1 entry." : "\(words.formatted()) entries.",
                         "teach me names, spellings and pronunciations.")
                  }
                  NavigationLink {
                    VoiceTerms(snippets: true)
                  } label: {
                    card(.snippets, snippets == 1 ? "1 shortcut." : "\(snippets.formatted()) shortcuts.",
                         "say a short phrase to write a longer one.")
                  }
                  NavigationLink {
                    Form {
                      Section {
                        Picker("dictation style.", selection: $s.db.style) {
                          ForEach(Style.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                      }.listRowBackground(PhoneTheme.card)
                      if s.db.style == .verbatim {
                        Text("verbatim keeps the original words, without cleanup or snippets.")
                          .foregroundStyle(.secondary).listRowBackground(PhoneTheme.card)
                      } else {
                        Section("writing instructions.") {
                          WritingInstructions(style: s.db.style)
                        }.textCase(nil).listRowBackground(PhoneTheme.card)
                      }
                    }.phoneForm().navigationTitle("style.")
                  } label: {
                    card(.style, s.db.style.label, "choose how your english dictation reads.")
                  }
                }
                VStack(spacing: 0) {
                  link("import and examples.", "square.and.arrow.down", .learn)
                  link("insights.", "chart.bar", .insights)
                }.padding(.horizontal, 6).padding(.top, 4)
              }
              .buttonStyle(.plain).padding(wide ? 24 : PhoneTheme.inset)
              .frame(maxWidth: wide ? 920 : 660)
              .frame(maxWidth: .infinity)
            }
          }
        }
        .background(PhoneTheme.paper).toolbar(.hidden, for: .navigationBar)
      }
    }

    private func card(_ item: VoiceSticker, _ value: String, _ hint: String) -> some View {
      HStack(spacing: 12) {
        let layout = type.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
          : AnyLayout(HStackLayout(spacing: 16))
        layout {
          item.frame(width: 62, height: 68).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 5) {
            Text(item.rawValue).font(.title3.bold())
            Text(value).font(.subheadline.weight(.medium)).monospacedDigit()
            Text(hint).font(.subheadline).foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
          .accessibilityHidden(true)
      }
      .multilineTextAlignment(.leading).padding(.horizontal, 18).padding(.vertical, 22)
      .background(PhoneTheme.card, in: RoundedRectangle(cornerRadius: PhoneTheme.radius))
      .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private func link(_ title: String, _ symbol: String, _ page: SectionID) -> some View {
      Button { open(page) } label: {
        HStack(spacing: 10) {
          Image(systemName: symbol).frame(width: 24)
          Text(title)
          Spacer()
          Image(systemName: "chevron.right").font(.caption.bold())
        }.font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
          .frame(minHeight: 48).contentShape(Rectangle())
      }
    }
  }

  private enum VoiceSticker: String, View {
    case speaker = "voice filter."
    case dictionary = "dictionary."
    case snippets = "snippets."
    case style = "style."

    var body: some View {
      switch self {
      case .speaker:
        ZStack {
          Circle().fill(.primary.opacity(0.1)).frame(width: 52, height: 52)
          Image(systemName: "person.wave.2.fill").font(.system(size: 36))
        }
      case .dictionary:
        ZStack {
          RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.2))
            .frame(width: 41, height: 51).rotationEffect(.degrees(9)).offset(x: 6, y: -3)
          ZStack {
            RoundedRectangle(cornerRadius: 8).fill(.primary)
            Text("a.").font(.system(size: 31, weight: .bold, design: .serif))
              .foregroundStyle(PhoneTheme.card).offset(y: -3)
            Image(systemName: "bookmark.fill").font(.system(size: 13))
              .foregroundStyle(.gray).offset(x: 10, y: 24)
          }.frame(width: 43, height: 53).rotationEffect(.degrees(-12)).offset(x: -4, y: 2)
        }
      case .snippets:
        ZStack {
          Image(systemName: "bubble.right.fill").font(.system(size: 38))
            .foregroundStyle(.primary.opacity(0.22)).rotationEffect(.degrees(12))
            .offset(x: 8, y: -10)
          Image(systemName: "bubble.left.fill").font(.system(size: 45))
            .overlay {
              HStack(spacing: 4) {
                ForEach(0..<3) { _ in Circle().fill(PhoneTheme.card).frame(width: 5, height: 5) }
              }.offset(y: -3)
            }.rotationEffect(.degrees(-9)).offset(x: -5, y: 8)
        }
      case .style:
        ZStack {
          Circle().fill(.primary.opacity(0.1)).frame(width: 52, height: 52)
          Image(systemName: "signature").font(.system(size: 39, weight: .medium))
            .rotationEffect(.degrees(-10)).offset(x: -3, y: 6)
          Image(systemName: "sparkle").font(.system(size: 20, weight: .bold))
            .offset(x: 18, y: -20)
        }
      }
    }
  }

  private extension Term {
    // Match Library.snippet even for disabled imports, which still need review.
    var isSnippet: Bool { inline != true && replacement != nil }
  }

  private struct VoiceTerms: View {
    @EnvironmentObject private var s: Studio
    @State private var search = ""
    @State private var editing: Term?
    let snippets: Bool

    var body: some View {
      List {
        Section {
          Button(snippets ? "add a snippet." : "add a word or pronunciation.", systemImage: "plus") {
            editing = Term(phrase: "", replacement: snippets ? "" : nil, enabled: true)
          }
        } footer: {
          Text(snippets
            ? "say just the shortcut, on its own. the whole dictation becomes your saved text."
            : "save a spelling or tell me how a word sounds. pronunciations work inside sentences.")
        }.listRowBackground(PhoneTheme.card)
        Section {
          ForEach(s.db.terms) { term in
            if term.isSnippet == snippets && (search.isEmpty
              || term.phrase.localizedCaseInsensitiveContains(search)
              || term.replacement?.localizedCaseInsensitiveContains(search) == true)
            {
              Button {
                editing = term
              } label: {
                HStack {
                  VStack(alignment: .leading, spacing: 4) {
                    Text(term.phrase).fontWeight(.medium)
                    if let replacement = term.replacement {
                      Text(replacement).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                  }
                  Spacer()
                  if !term.enabled { Text("off.").font(.caption).foregroundStyle(.secondary) }
                  Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
              }.buttonStyle(.plain)
            }
          }
        }.listRowBackground(PhoneTheme.card)
      }
      .phoneForm().navigationTitle(snippets ? "snippets." : "dictionary.")
      .searchable(text: $search, prompt: "search.")
      .sheet(item: $editing) { term in VoiceTermEditor(term: term) }
    }
  }

  private struct VoiceTermEditor: View {
    @EnvironmentObject private var s: Studio
    @Environment(\.dismiss) private var dismiss
    private enum Kind { case word, pronunciation, snippet }
    @State private var term: Term
    @State private var kind: Kind

    init(term: Term) {
      self.term = term
      kind = term.isSnippet ? .snippet : term.inline == true ? .pronunciation : .word
    }

    private var phrase: String { term.phrase.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool {
      guard !phrase.isEmpty else { return false }
      switch kind {
      case .word: return true
      case .pronunciation: return validSpelling(term.replacement ?? "")
      case .snippet:
        return term.replacement?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
      }
    }

    private func field(_ label: String, text: Binding<String>, axis: Axis = .horizontal) -> some View {
      VStack(alignment: .leading, spacing: 6) {
        Text(label).font(.caption).foregroundStyle(.secondary)
        TextField(label, text: text, prompt: Text(""), axis: axis)
          .lineLimit(1...8).textInputAutocapitalization(.never).autocorrectionDisabled()
      }
    }

    var body: some View {
      let index = s.db.terms.firstIndex { $0.id == term.id }
      NavigationStack {
        Form {
          Section {
            if index != nil || !term.isSnippet {
              Picker("entry.", selection: $kind) {
                Text("word.").tag(Kind.word)
                Text("pronunciation.").tag(Kind.pronunciation)
                if index != nil { Text("snippet.").tag(Kind.snippet) }
              }
            }
            let prompt = kind == .snippet ? "spoken shortcut." : kind == .pronunciation ? "heard as." : "word."
            field(prompt, text: $term.phrase)
            if kind != .word {
              field(kind == .snippet ? "expanded text." : "write as.", text: Binding(
                get: { term.replacement ?? "" }, set: { term.replacement = $0 }
              ), axis: .vertical)
            }
          } footer: {
            if kind == .pronunciation {
              Text("use one line of up to 80 characters. check both spellings, especially for medical terms.")
            }
          }.listRowBackground(PhoneTheme.card)
          Section {
            TermScope(scope: $term.scope)
            Toggle("enabled.", isOn: $term.enabled)
          }.listRowBackground(PhoneTheme.card)
          if let index {
            Button("remove.", role: .destructive) {
              s.db.terms.remove(at: index)
              dismiss()
            }.listRowBackground(PhoneTheme.card)
          }
        }
        .phoneForm().navigationTitle(kind == .snippet ? "snippet." : "dictionary.")
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("cancel.") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("save.") {
              var saved = term
              saved.phrase = phrase
              saved.inline = kind == .pronunciation
              if kind == .word { saved.replacement = nil }
              if let index { s.db.terms[index] = saved } else { s.db.terms.insert(saved, at: 0) }
              dismiss()
            }.disabled(!valid)
          }
        }
      }
    }
  }
#endif

struct Personal: View {
  @EnvironmentObject var s: Studio
  @State var importing = false
  #if os(macOS)
    @State var phrase = ""
    @State var replacement = ""
    @State private var inline = false
    @State private var scope: Style?
  #endif
  @State var search = ""
  var body: some View {
    NavigationStack {
      List {
        Section("wispr import.") {
          Button("import dictionary or dictations.", systemImage: "square.and.arrow.down") {
            importing = true
          }
          #if APP_STORE && os(iOS)
            Text(
              "imported items start disabled. review before enabling. approved examples guide apple intelligence on this iphone and aren’t sent to your mac."
            ).font(.caption)
          #else
            Text(
              "imported items start disabled. review before enabling. approved examples guide apple intelligence. openwhispr uses enabled vocabulary and pronunciation entries."
            ).font(.caption)
          #endif
          Text(
            "\(s.db.examples.count) examples • \(s.db.examples.filter(\.approved).count) approved • \(s.db.examples.filter(\.holdout).count) reserved."
          )
        }.textCase(nil)
        #if os(iOS)
          .listRowBackground(PhoneTheme.card)
        #endif
        #if os(iOS)
          Section("review imports.") {
            NavigationLink("dictionary.") { VoiceTerms(snippets: false) }
            NavigationLink("snippets.") { VoiceTerms(snippets: true) }
          }.textCase(nil).listRowBackground(PhoneTheme.card)
        #else
        Section("vocabulary and snippets.") {
          Picker("entry.", selection: $inline) {
            Text("word or snippet.").tag(false)
            Text("pronunciation.").tag(true)
          }
          TermScope(scope: $scope)
          TextField(inline ? "heard as, e.g. e g f r." : "phrase.", text: $phrase)
          TextField(
            inline ? "write as, e.g. eGFR." : "optional whole-utterance expansion.",
            text: $replacement)
          if inline {
            Text(
              "replaces whole words inside sentences. verbatim keeps the original. check both spellings, especially for medical terms."
            ).font(.caption)
          }
          Button("add term.") {
            s.db.terms.insert(
              Term(
                phrase: phrase.trimmingCharacters(in: .whitespacesAndNewlines),
                replacement: replacement.isEmpty ? nil : replacement, enabled: true, inline: inline,
                scope: scope),
              at: 0)
            phrase = ""
            replacement = ""
          }.disabled(
            phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              || (inline && !validSpelling(replacement)))
          ForEach($s.db.terms) { $term in
            DisclosureGroup(term.phrase) {
              TextField("phrase.", text: $term.phrase)
              TextField(
                "expansion.",
                text: Binding(
                  get: { term.replacement ?? "" }, set: { term.replacement = $0.isEmpty ? nil : $0 }
                ))
              if let spelling = term.replacement, validSpelling(spelling) {
                Toggle(
                  "replace inside sentences.",
                  isOn: Binding(
                    get: { term.inline == true }, set: { term.inline = $0 }))
              }
              TermScope(scope: $term.scope)
              Toggle("enabled.", isOn: $term.enabled)
              Button("remove.", role: .destructive) { s.db.terms.removeAll { $0.id == term.id } }
            }
          }
        }.textCase(nil)
        #endif
        Section("examples.") {
          ForEach($s.db.examples) { $item in
            if search.isEmpty || item.raw.localizedCaseInsensitiveContains(search) {
              DisclosureGroup {
                Text(item.raw).foregroundStyle(.secondary)
                TextField("preferred text.", text: $item.cleaned, axis: .vertical).disabled(
                  item.holdout)
                if item.holdout {
                  Text("evaluation only.")
                } else {
                  Toggle("use for cleanup.", isOn: $item.approved)
                }
                Button("delete example.", role: .destructive) {
                  s.db.examples.removeAll { $0.id == item.id }
                }
              } label: {
                Text(item.raw).lineLimit(1)
              }
            }
          }
        }.textCase(nil)
        #if os(iOS)
          .listRowBackground(PhoneTheme.card)
        #endif
      }
      #if os(iOS)
        .phoneForm().navigationTitle("import and examples.")
      #else
        .navigationTitle("personalization.")
      #endif
        .searchable(text: $search, prompt: "search.")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
          do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try s.db.importJSON(Data(contentsOf: url))
            try s.persist()
            s.status = "imported for review."
          } catch { s.status = error.localizedDescription }
        }
    }
  }
}

struct TermScope: View {
  @Binding var scope: Style?
  var body: some View {
    Picker("apply to.", selection: $scope) {
      Text("all edited styles.").tag(nil as Style?)
      ForEach(Style.allCases.filter { $0 != .verbatim }, id: \.self) { style in
        Text(style.label).tag(Optional(style))
      }
    }
  }
}

private struct WritingInstructions: View {
  @EnvironmentObject private var s: Studio
  let style: Style

  var body: some View {
    TextField(
      "preferences.",
      text: Binding(
        get: { s.db.instructions[style.rawValue] ?? style.instruction },
        set: { s.db.instructions[style.rawValue] = $0 }), axis: .vertical)
    Button("reset style.") { s.db.instructions.removeValue(forKey: style.rawValue) }
  }
}

struct SettingsView: View {
  @EnvironmentObject var s: Studio
  #if APP_STORE && os(iOS)
    @State private var testingCleanup = false
    private var cleanupWorking: Bool { testingCleanup }
  #else
    @ObservedObject private var model = ModelInstallation.shared
    private var cleanupWorking: Bool { model.working }
  #endif
  @State private var secret = ""
  @State private var bundle = ""
  @State private var reveal = false
  @State private var editing = Style.natural
  @State private var comparing = false
  @State private var query = ""
  @AppStorage("displayName") private var name = ""
  @AppStorage("appearance") private var theme = "Dark"
  @AppStorage("recordAppNames") private var recordApps = true
  #if APP_STORE && os(iOS)
    private var preferMacCleanup: Bool { s.db.cleanup == .openWhispr && s.language.allowsEnglishStyle }
  #elseif os(iOS)
    @AppStorage("preferMacCleanup") private var preferMacCleanup = true
  #endif
  private var pages: [PreferencesPage] { PreferencesPage.allCases.filter { $0.matches(query) } }

  var body: some View {
    panel.sheet(isPresented: $comparing, onDismiss: s.closeComparison) {
      SpeechComparison().environmentObject(s)
    }
  }
  @ViewBuilder private var panel: some View {
    #if os(macOS)
      HStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("search settings.", text: $query).textFieldStyle(.plain)
            if !query.isEmpty {
              Button("clear.", systemImage: "xmark.circle.fill") { query = "" }.buttonStyle(.plain)
                .labelStyle(.iconOnly)
            }
          }.padding(9).surface(radius: 8)
          Text("settings.").font(.caption.weight(.semibold)).tracking(1.2).foregroundStyle(
            .secondary
          ).padding(.top, 13).padding(.bottom, 4)
          ForEach(pages, id: \.self) { page in
            Button {
              s.preferences = page
            } label: {
              HStack(spacing: 9) {
                Image(systemName: page.icon).frame(width: 18)
                Text(page.rawValue).fontWeight(.medium)
                Spacer()
              }.padding(.horizontal, 9).frame(height: 35).contentShape(Rectangle())
                .background(
                  Color.primary.opacity(s.preferences == page ? 0.09 : 0),
                  in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain)
          }
          if pages.isEmpty { Text("no settings found.").foregroundStyle(.secondary) }
          Spacer()
        }.padding(15).frame(width: 202).background(Color.primary.opacity(0.032))
        Divider()
        VStack(alignment: .leading, spacing: 4) {
          Text(s.preferences.rawValue).font(.system(size: 28, design: .serif)).padding(
            .horizontal, 24
          ).padding(.top, 25)
          Form {
            switch s.preferences {
            case .general:
              DesktopPreferences()
              appearance
            case .speech: speech
            case .styles: styles
            case .connection: connection
            case .performance: performance
            case .privacy: privacy
            }
          }.formStyle(.grouped).scrollContentBackground(.hidden).id(s.preferences)
        }.frame(maxWidth: 730, maxHeight: .infinity, alignment: .topLeading).frame(
          maxWidth: .infinity)
      }.onChange(of: query) { _, _ in
        if !pages.contains(s.preferences), let first = pages.first { s.preferences = first }
      }.onChange(of: s.preferences) { _, page in
        reveal = false
        if !pages.contains(page) { query = "" }
      }
    #else
      Form {
        Section {
          page("speech and cleanup.", "waveform") { speech }
          page("writing instructions.", "textformat") { styles }
          page("action button.", "iphone") { actionButton }
          page("connect to mac.", "desktopcomputer") { connection }
        }.listRowBackground(PhoneTheme.card)
        appearance.listRowBackground(PhoneTheme.card)
        Section {
          page("performance.", "gauge.with.dots.needle.33percent") { performance }
          page("privacy.", "lock") { privacy }
          PrivacyPolicyLink()
        }.listRowBackground(PhoneTheme.card)
        Section {
          page("support the maker.", "heart") { MakerTips() }
        }.listRowBackground(PhoneTheme.card)
      }.phoneForm()
    #endif
  }
  #if os(iOS)
    private func page<Content: View>(
      _ title: String, _ symbol: String, @ViewBuilder content: @escaping () -> Content
    ) -> some View {
      NavigationLink {
        VStack(spacing: 0) {
          StatusLine()
          Form { content().listRowBackground(PhoneTheme.card) }.phoneForm()
        }.background(PhoneTheme.paper).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
      } label: {
        Label(title, systemImage: symbol)
      }
    }

    private var actionButton: some View {
      Section("action button.") {
        Text(
          "on an iphone with an action button, open settings › action button › shortcut, choose microphonia., then pick one of these."
        ).font(.callout)
        choice(
          "keyboard dictation.",
          "keep the keyboard open in your chat. press to speak, then press again or tap stop. this shortcut closes the mic after each message, even with always ready selected.",
          "keyboard")
        Text(
          "prepare offline speech once. allow full access for the keyboard and live activities for microphonia. you can also run this shortcut from control center."
        ).font(.caption).foregroundStyle(.secondary)
        choice("dictate.", "record, then copy the result and save it to history.", "mic")
        choice("dictate to scratchpad.", "record into a new note.", "note.text")
        choice(
          "toggle remote dictation.", "type at your mac’s cursor. pair your mac first.",
          "desktopcomputer")
        choice("cancel dictation.", "discard the current recording.", "xmark")
        Text(
          "clipboard, scratchpad and remote dictation open the app. press again to finish."
        ).font(.caption).foregroundStyle(.secondary)
      }.textCase(nil)
    }
    private func choice(_ title: String, _ detail: String, _ symbol: String) -> some View {
      Label {
        VStack(alignment: .leading, spacing: 2) {
          Text(title).fontWeight(.medium)
          Text(detail).font(.caption).foregroundStyle(.secondary)
        }
      } icon: {
        Image(systemName: symbol)
      }
    }
  #endif
  private var appearance: some View {
    Section("appearance.") {
      #if os(macOS)
        TextField("first name.", text: $name, prompt: Text("use mac account name."))
      #endif
      Picker("theme.", selection: $theme) {
        ForEach(["System", "Light", "Dark"], id: \.self) { value in
          Text(value.lowercased() + ".").tag(value)
        }
      }
      #if os(macOS)
        Button("show setup tip on home.") {
          UserDefaults.standard.removeObject(forKey: "hiddenTip")
          s.section = .dictate
        }
      #endif
    }.textCase(nil)
  }
  private var privacy: some View {
    Section("local data.") {
      #if os(macOS)
        Toggle("include app names in new dictations.", isOn: $recordApps)
        Text(
          "records the receiving app name after a successful insertion. window titles and website addresses are excluded."
        ).font(.caption)
      #endif
      Text(
        "insights use saved history on this device. delete a dictation in history to remove it from your profile. saved notes and approved examples are separate."
      ).font(.callout).foregroundStyle(.secondary)
    }.textCase(nil)
  }
  @ViewBuilder private var speech: some View {
    Section("speech recognition.") {
      SpeechLanguagePicker()
      if s.language == .arabic {
        LabeledContent("recognition.", value: "apple dictation.")
      } else {
        Picker("recognition.", selection: $s.useDictation) {
          Text("speechtranscriber.").tag(false)
          Text("dictation + vocabulary.").tag(true)
        }.disabled(s.active != nil || s.busy || s.comparisonID != nil)
      }
      if s.language == .automatic {
        VStack(alignment: .leading, spacing: 5) {
          Text(SpeechLanguagePicker.automaticInfo)
          Text("styles, cleanup, vocabulary and snippets apply only to english.")
          if s.needsPreparation { Text(SpeechLanguagePicker.automaticSetup) }
        }.font(.caption)
      } else if s.language == .english {
        Text("prepare speech after switching. speech recognition uses up to 100 enabled vocabulary phrases. snippets and emails are excluded.")
          .font(.caption)
      } else {
        Text("prepare speech after switching. dictation keeps the original language and skips english cleanup, styles and snippets.")
          .font(.caption)
      }
      Button("prepare offline speech.", systemImage: "arrow.down.circle") {
        Task { await s.prepare() }
      }
      .disabled(s.active != nil || s.busy || s.comparisonID != nil)
      if s.language == .english {
        Button("compare on my voice.", systemImage: "waveform.badge.mic") {
          s.openComparison()
          comparing = s.comparisonID != nil
        }.disabled(
          cleanupWorking || s.active != nil || s.busy || s.armedUntil != nil || s.comparisonID != nil)
        if s.armedUntil != nil {
          Text("end the keyboard mic session before testing.").font(.caption)
        }
      }
    }.textCase(nil)
    if s.language.allowsEnglishStyle {
      #if APP_STORE && os(iOS)
        CleanupControls(testing: $testingCleanup)
        if preferMacCleanup {
          Section {
            page("connect to mac.", "desktopcomputer") { connection }
          }
        }
      #else
        CleanupControls()
      #endif
    }
  }
  @ViewBuilder private var performance: some View {
    let reports = s.stats.reports
    Section("session performance.") {
      if reports.isEmpty {
        Text("finish a dictation to see recognition, cleanup and delivery times.").foregroundStyle(
          .secondary)
      } else {
        if let last = s.stats.last {
          LabeledContent("last cleanup.", value: CleanupEngine.label(last.engine) + ".")
          LabeledContent("recognition.", value: "\(Int(last.speech * 1000)) ms")
          LabeledContent("cleanup.", value: "\(Int(last.cleanup * 1000)) ms")
          LabeledContent("after cleanup.", value: "\(Int(last.delivery * 1000)) ms")
          LabeledContent("stop to handoff.", value: "\(Int(last.total * 1000)) ms")
        } else {
          Label("last dictation failed.", systemImage: "exclamationmark.triangle")
        }
        ForEach(reports, id: \.route) { report in
          DisclosureGroup {
            PerformanceDetails(report: report)
          } label: {
            LabeledContent(
              report.route.rawValue.lowercased() + ".",
              value: "\(report.completed) completed · \(report.failures.values.reduce(0, +)) failed."
            )
          }
        }
        Text(
          "last 101 attempts on this device. timing includes successes only. handoff ends at the mac acknowledgement, keyboard queue, cursor insertion or local note save."
        ).font(.caption)
        if let json = s.stats.json {
          ShareLink(item: json) {
            Label("share performance summary.", systemImage: "square.and.arrow.up")
          }
        }
        Text("includes counts, timings and memory samples. your recordings and text stay private.")
          .font(.caption).foregroundStyle(.secondary)
        Button("reset measurements.") { s.stats.reset() }.disabled(s.busy || s.active != nil)
      }
    }.textCase(nil)
  }
  @ViewBuilder private var styles: some View {
    Section("writing instructions.") {
      if s.language == .automatic {
        Text("styles apply only to recordings detected as english.").font(.caption)
      }
      Picker("edit style.", selection: $editing) {
        ForEach(Style.allCases, id: \.self) { Text($0.label).tag($0) }
      }
      if editing != .verbatim { WritingInstructions(style: editing) }
    }.textCase(nil)
    #if os(macOS)
      Section("per-app style.") {
        TextField("bundle identifier (e.g. com.apple.Notes).", text: $bundle)
        Button("assign \(editing.label)") {
          s.db.appStyles[bundle] = editing
          bundle = ""
        }.disabled(bundle.isEmpty)
        ForEach(s.db.appStyles.keys.sorted(), id: \.self) { name in
          HStack {
            Text(name)
            Spacer()
            Text(s.db.appStyles[name]?.label ?? "")
            Button("remove.") { s.db.appStyles.removeValue(forKey: name) }
          }
        }
      }
    #endif
  }
  #if os(iOS)
    private func pairAndCheck() async {
      do {
        if !secret.isEmpty {
          try Key.save(secret.trimmingCharacters(in: .whitespacesAndNewlines))
          secret = ""
        }
        let host = s.db.host
        let pairing = try await Client.shared.send(Wire(action: .ping), host: host)
        s.noteMacReachable(pairing.ok, reason: pairing.ok ? nil : pairing.message)
        s.status = pairing.message
        guard pairing.ok, host == s.db.host else { return }
        UserDefaults.standard.set(host, forKey: "macCleanupHost")
        guard preferMacCleanup else { return }
        let probe = Wire(action: .prepareCleanup)
        let reply = try? await Client.shared.send(probe, host: host)
        guard preferMacCleanup, host == s.db.host else { return }
        s.status = reply?.ok == true && reply?.id == probe.id
          ? "mac paired. mac cleanup is ready."
          : "mac paired. mac cleanup is unavailable. cleanup will run on this iphone."
      } catch {
        s.noteMacReachable(false, reason: error.localizedDescription)
        s.status = error.localizedDescription
      }
    }
  #endif
  @ViewBuilder private var connection: some View {
    #if os(iOS)
      Section("tailscale.") {
        TextField("mac.tailnet.ts.net:8443", text: $s.db.host).textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        SecureField("mac pairing key.", text: $secret)
        Button("pair and check.") { Task { await pairAndCheck() } }
        Button("sync notes with mac.") {
          Task { do { try await s.sync() } catch { s.status = error.localizedDescription } }
        }
        Text(
          "sync exchanges all scratchpad notes and deletions. history and examples stay on this device."
        ).font(.caption)
      }.textCase(nil)
      Section("automatic cleanup.") {
        #if APP_STORE
          if preferMacCleanup {
            Text("paired mac selected. pair and check also tests whether your mac is ready for cleanup.")
            Text(
              "only english text segments and the style name go to your mac over tailscale. audio and your library stay here. if your mac is unavailable, cleanup runs on this iphone."
            ).font(.caption)
          } else {
            Text("cleanup runs on this iphone. pairing doesn’t turn on mac cleanup.")
            Text(
              "for english dictation, choose paired mac in settings › speech and cleanup. send to mac and note sync work independently."
            ).font(.caption)
          }
        #else
          Toggle("prefer mac for openwhispr cleanup.", isOn: $preferMacCleanup).tint(.gray)
          Text(
            "when your paired mac is available, openwhispr cleanup sends only english text segments and your style over tailscale. it never sends audio or your library."
          ).font(.caption)
          Text(
            "if your mac is unavailable or this is off, cleanup runs on this iphone. you can still send dictation to your mac."
          ).font(.caption)
        #endif
      }.textCase(nil)
    #else
      Section("mac receiver.") {
        Text(
          "use tailscale serve to proxy https to http://127.0.0.1:8765. use a separate https port if 443 is taken. only pair your own phone."
        )
        Text(
          "pairing lets your phone insert text, sync scratchpad notes and use openwhispr on this mac. automatic cleanup returns text to your phone without saving or inserting it here."
        ).font(.caption)
        Button(reveal ? "hide key." : "show pairing key.") { reveal.toggle() }
        if reveal {
          Text(Key.read() ?? "no key.").textSelection(.enabled).font(.body.monospaced())
        }
        Button("rotate pairing key.") {
          do {
            try s.receiver.rotate()
            reveal = false
            s.status = "pair your phone again."
          } catch { s.status = error.localizedDescription }
        }
      }
    #endif
  }
}

#if !APP_STORE || !os(iOS)
@MainActor private final class ModelInstallation: ObservableObject {
  static let shared = ModelInstallation()
  @Published var installed = ModelStore.installed
  @Published var message: String?
  @Published var work: Task<Void, Never>?
  @Published var testing = false
  var working: Bool { testing || work != nil }

  func start(removing: Bool = false) {
    guard !working else { return }
    message = nil
    work = Task {
      do {
        if removing {
          try await ModelStore.remove()
        } else {
          try await ModelStore.download()
        }
      } catch {
        if !Task.isCancelled { message = error.localizedDescription }
      }
      installed = ModelStore.installed
      work = nil
    }
  }
}
#endif

private struct PerformanceDetails: View {
  let report: SessionMetrics.Report

  @ViewBuilder private func timing(_ name: String, _ value: SessionMetrics.Latency?) -> some View {
    if let value {
      LabeledContent("\(name) · \(value.n).", value: "\(Int(value.p50)) / \(Int(value.p95)) ms")
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if report.completed > 0 {
        Text("median / 95th percentile.").font(.caption).foregroundStyle(.secondary)
        timing("stop to handoff", report.totalMs)
        timing("recognition", report.speechMs)
        timing("cleanup", report.cleanupMs)
        timing("cleanup to mac", report.remoteAfterCleanupMs)
        timing("up to 10s, after first", report.shortAfterFirstMs)
        ForEach(report.engines.keys.sorted(), id: \.self) { name in
          LabeledContent(name.lowercased() + ".", value: "\(report.engines[name, default: 0])")
        }
      }
      ForEach(report.failures.keys.sorted(), id: \.self) { name in
        LabeledContent("\(name) failures.", value: "\(report.failures[name, default: 0])")
      }
      if let highest = report.highestCompletionMiB {
        Divider()
        LabeledContent("highest sampled.", value: String(format: "%.1f MiB", highest))
        if let growth = report.completionGrowthMiB {
          LabeledContent("first to last.", value: String(format: "%+.1f MiB", growth))
        }
        if let idle = report.idle60MiB {
          LabeledContent("after 60s idle.", value: String(format: "%.1f MiB", idle))
        }
        Text("host app memory after handoff. brief peaks and speech services are excluded.")
          .font(.caption).foregroundStyle(.secondary)
      }
    }.font(.callout).monospacedDigit().padding(.vertical, 6)
  }
}

#if APP_STORE && os(iOS)
private struct CleanupControls: View {
  @EnvironmentObject private var s: Studio
  @Environment(\.scenePhase) private var phase
  @Binding var testing: Bool
  @AppStorage("macCleanupHost") private var pairedHost = ""
  @State private var apple = CleanupReadiness.unknown
  @State private var test: CleanupProbe?

  private var selection: Binding<CleanupEngine> {
    Binding(
      get: {
        if s.db.cleanupSelection == nil && apple != .available { return .rules }
        return s.db.cleanup
      },
      set: { engine in
        if engine == .openWhispr {
          // Only this explicit choice overrides an earlier opt-out in a personal build.
          UserDefaults.standard.set(true, forKey: "preferMacCleanup")
        }
        s.db.cleanup = engine
        test = nil
      })
  }

  var body: some View {
    Section("text cleanup.") {
      Picker("engine.", selection: selection) {
        Text("apple intelligence.").tag(CleanupEngine.apple)
        Text("basic.").tag(CleanupEngine.rules)
        Text("paired mac.").tag(CleanupEngine.openWhispr)
      }
      switch selection.wrappedValue {
      case .apple:
        Text(test?.detail ?? apple.guidance).font(.callout).foregroundStyle(.secondary)
        if let test {
          Text("sample engine · \(CleanupEngine.label(test.engine)).").font(.caption)
        }
        Button(testing ? "testing…" : "test cleanup.", systemImage: "arrow.clockwise") {
          testing = true
          Task {
            let result = await SpeechEngine.testCleanup()
            apple = result.state
            test = result
            testing = false
          }
        }
        Text("uses one built-in sentence. your microphone and history stay untouched.")
          .font(.caption).foregroundStyle(.secondary)
      case .rules:
        Text("basic cleanup uses rules on this iphone. no language model or mac is needed.")
          .font(.callout).foregroundStyle(.secondary)
        if s.db.cleanupSelection == nil && s.db.useAI {
          Text("apple intelligence will be used when available.").font(.caption)
        }
      case .openWhispr:
        if let endpoint = TailnetEndpoint.url(pairedHost), endpoint == TailnetEndpoint.url(s.db.host) {
          LabeledContent("paired host.", value: pairedHost)
        } else {
          Label("using this iphone until you pair a mac below.", systemImage: "link")
        }
        Text(
          "sends english text segments and the style name to your paired mac over tailscale for cleanup. audio, saved examples and custom instructions stay on this iphone."
        ).font(.callout)
        Text(
          "without a ready mac, or for custom instructions, this iphone uses apple intelligence when available and basic cleanup otherwise."
        ).font(.caption).foregroundStyle(.secondary)
        if s.db.instructions[Style.natural.rawValue] == nil {
          Picker("natural cleanup.", selection: $s.db.naturalCleanup) {
            Text("paired mac.").tag(NaturalCleanup.model)
            Text("automatic.").tag(NaturalCleanup.automatic)
            Text("basic.").tag(NaturalCleanup.basic)
          }
          if s.db.naturalCleanup == .automatic {
            Text("short, complete messages stay on this iphone using basic cleanup.")
              .font(.caption).foregroundStyle(.secondary)
          }
        }
      }
    }
    .textCase(nil)
    .disabled(testing || s.busy || s.active != nil || s.comparisonID != nil)
    .onAppear { apple = SpeechEngine.readiness }
    .onChange(of: phase) { _, phase in
      if phase == .active {
        apple = SpeechEngine.readiness
        test = nil
      }
    }
  }
}
#else
private struct CleanupControls: View {
  @EnvironmentObject private var s: Studio
  @Environment(\.scenePhase) private var phase
  @ObservedObject private var model = ModelInstallation.shared
  @State private var apple = CleanupReadiness.unknown
  @State private var test: CleanupProbe?
  private var local: Bool { s.db.cleanup == .openWhispr }
  private var naturalGuidance: String {
    if s.db.instructions[Style.natural.rawValue] != nil {
      return "your natural instructions always use openwhispr. clear them to apply this setting."
    }
    switch s.db.naturalCleanup {
    case .model:
      return "use the model for natural dictation, including short messages."
    case .automatic:
      return
        "use basic for short, punctuated messages that look complete. openwhispr handles the rest."
    case .basic:
      return "skip the model for natural dictation. keep snippets and inline replacements."
    }
  }
  private var working: Bool { model.working }
  private var recording: Bool { s.busy || s.active != nil || s.comparisonID != nil }

  private func refresh() {
    if s.db.cleanup == .apple { apple = SpeechEngine.readiness }
    model.installed = ModelStore.installed
    test = nil
  }

  var body: some View {
    Section("text cleanup.") {
      Picker("engine.", selection: $s.db.cleanup) {
        ForEach(CleanupEngine.allCases, id: \.self) {
          Text(CleanupEngine.label($0.rawValue) + ".").tag($0)
        }
      }.disabled(working || recording)
      if local {
        Label(
          model.installed ? "installed on this device." : "offline after download.",
          systemImage: model.installed ? "checkmark.circle.fill" : "arrow.down.circle"
        )
        .font(.subheadline.bold())
        #if os(iOS)
          Text(
            "english cleanup can use your paired mac over tailscale. manage this in settings › connect to mac."
          ).font(.callout).foregroundStyle(.secondary)
        #else
          Text("english dictation cleanup runs on this mac.").font(.callout).foregroundStyle(.secondary)
        #endif
        Text(
          "medical and developer styles check for changes to terms, doses and code. always review critical text."
        ).font(.callout).foregroundStyle(.secondary)
        if model.installed {
          VStack(alignment: .leading, spacing: 8) {
            Text("natural cleanup.").fontWeight(.medium)
            Picker("natural cleanup.", selection: $s.db.naturalCleanup) {
              ForEach(NaturalCleanup.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).disabled(working || recording)
            Text(naturalGuidance).font(.caption).foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }.padding(.vertical, 4)
        }
        if let work = model.work {
          HStack {
            ProgressView().controlSize(.small)
            Text(model.installed ? "updating model…" : "downloading and verifying…")
            Spacer()
            Button("cancel.") { work.cancel() }.buttonStyle(.borderless)
          }
        } else if model.installed {
          if ModelStore.upgradable {
            Button(
              "download the more accurate model · \(ModelStore.downloadSize).",
              systemImage: "arrow.down.circle"
            ) {
              test = nil
              model.start()
            }.disabled(working || recording)
          }
          Button("remove model.", role: .destructive) {
            test = nil
            model.start(removing: true)
          }.disabled(working || recording)
        } else {
          Button(
            "download openwhispr · \(ModelStore.downloadSize).", systemImage: "arrow.down.circle"
          ) {
            test = nil
            model.start()
          }.disabled(working || recording)
          Text("local cleanup stays basic until installation finishes. keep the app open.")
            .font(.caption)
        }
        if let message = model.message {
          #if os(iOS)
            Label(message, systemImage: "exclamationmark.triangle")
          #else
            Text(message).foregroundStyle(.orange)
          #endif
        }
        Link("openwhispr text edit · agpl-3.0.", destination: ModelStore.page).font(.caption)
      } else if test == nil {
        Text(s.db.cleanup == .apple ? apple.guidance : CleanupReadiness.disabled.guidance)
          .font(.callout).foregroundStyle(.secondary)
      }
      if let test {
        Text(test.detail).font(.callout)
        Text("sample engine · \(CleanupEngine.label(test.engine)).").font(.caption).textSelection(
          .enabled)
      }
      if s.db.cleanup == .apple || (local && model.installed) {
        Button(
          model.testing
            ? "testing…"
            : (local && s.db.naturalCleanup != .model ? "test openwhispr." : "test cleanup."),
          systemImage: "arrow.clockwise"
        ) {
          model.testing = true
          Task {
            let result = await SpeechEngine.testCleanup(s.db.cleanup)
            if !local { apple = result.state }
            test = result
            model.testing = false
          }
        }.disabled(working || recording)
        Text("uses one built-in sentence. your microphone and history stay untouched.")
          .font(.caption).foregroundStyle(.secondary)
      }
    }.textCase(nil)
    .onAppear { refresh() }
    .onChange(of: phase) { _, phase in if phase == .active { refresh() } }
    .onChange(of: s.db.cleanup) { prior, engine in
      refresh()
      if prior == .openWhispr && engine != .openWhispr {
        Task { await LocalDecoder.shared.unload() }
      }
    }
    .onChange(of: s.db.naturalCleanup) { _, mode in
      test = nil
      if local && mode == .basic { Task { await LocalDecoder.shared.unload() } }
    }
  }
}

#endif

private struct SpeechComparison: View {
  @EnvironmentObject private var s: Studio
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @State private var showSummary = false
  #if os(iOS)
    private let accent = Color.primary
    private let promptInk = PhoneTheme.card
  #else
    private let accent = Color.teal
    private let promptInk = Color.mint
  #endif
  private var recording: Bool { s.active == .comparison }
  private var script: VoiceScript { s.voiceScript }
  private var samples: [VoiceCheck.Reading] { s.voiceCheck.readings(for: script) }
  private var prompts: [VoiceScript] { VoiceScript.allCases }
  private var completed: Int { prompts.filter { paired($0) }.count }
  private func paired(_ script: VoiceScript) -> Bool {
    s.voiceCheck.readings(for: script).count == 2
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          HStack {
            Menu {
              ForEach(prompts) { prompt in
                Button(
                  prompt.rawValue, systemImage: paired(prompt) ? "checkmark.circle.fill" : "circle"
                ) {
                  s.selectScript(prompt)
                }
              }
            } label: {
              Label(script.rawValue, systemImage: "waveform")
            }.fixedSize().disabled(s.busy || recording)
            Spacer()
            Text("\(completed) of \(prompts.count) paired.").font(.caption.monospacedDigit())
              .foregroundStyle(.secondary)
          }
          HStack(spacing: 5) {
            ForEach(prompts) { prompt in
              Capsule().fill(paired(prompt) ? accent : Color.secondary.opacity(0.18)).frame(
                height: 4)
            }
          }.accessibilityHidden(true)
          promptCard
          if !s.busy && !recording {
            if s.status != "ready." && s.status != "stopped." {
              Text(s.status).font(.callout).foregroundStyle(.secondary)
            }
            if samples.isEmpty {
              Text(
                "read the words as shown, including hesitations. each model hears the same take. recording stops at 30 seconds."
              )
              .font(.callout)
              Text(
                "speech assets may download during setup. audio is deleted after testing. closing clears the results. nothing goes to history, the keyboard or your mac cursor."
              )
              .font(.caption).foregroundStyle(.secondary)
            } else {
              ForEach(samples) { sample in result(sample) }
              DisclosureGroup("expected text.") {
                Text(script.expected).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.top, 6)
              }
              Text(
                "word edits ignore punctuation and case. both results use your settings for the \(script.style.rawValue.lowercased()) style."
              ).font(.caption).foregroundStyle(.secondary)
            }
            if let json = s.voiceCheck.json {
              Divider()
              summary(s.voiceCheck.report, json: json)
            }
          }
        }.padding(20)
      }
      #if os(iOS)
        .background(PhoneTheme.paper).navigationBarTitleDisplayMode(.inline)
      #endif
      .navigationTitle("compare on my voice.")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("close.") { dismiss() }
        }
      }
    }
    #if os(macOS)
      .frame(width: 540, height: 610)
    #endif
    .onChange(of: phase) { _, value in
      if value == .background { s.interruptComparison() }
    }
  }

  private var promptCard: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("read this aloud.", systemImage: "text.bubble").font(.subheadline.weight(.semibold))
        .foregroundStyle(promptInk)
      Text(script.spoken).font(.system(.title2, design: .rounded, weight: .medium))
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 10) {
        if s.busy {
          ProgressView().controlSize(.small).tint(promptInk)
          Text(s.status).font(.callout)
        } else if !s.comparisonReady {
          Button("prepare both models.", systemImage: "arrow.down.circle") {
            Task { await s.prepareComparison() }
          }.buttonStyle(.borderedProminent)
          #if os(iOS)
            .tint(promptInk).foregroundStyle(Color.primary)
          #endif
        } else {
          Button(
            recording ? "stop." : (samples.isEmpty ? "record." : "retry."),
            systemImage: recording ? "stop.fill" : "mic.fill"
          ) {
            Task { await s.toggle(.comparison) }
          }.buttonStyle(.borderedProminent)
          #if os(iOS)
            .tint(promptInk).foregroundStyle(Color.primary)
          #else
            .tint(recording ? Color.red : Color.teal)
          #endif
          if recording {
            Meter(level: s.level, bars: 8).foregroundStyle(promptInk)
            Spacer()
            Button("cancel.") { s.cancel() }.buttonStyle(.plain)
          } else if !samples.isEmpty {
            Spacer()
            if let next = prompts.first(where: { $0 != script && !paired($0) }) {
              Button("next.", systemImage: "arrow.right") { s.selectScript(next) }
                .buttonStyle(.plain).help(next.rawValue)
            } else if completed == prompts.count {
              Label("complete.", systemImage: "checkmark.circle.fill").font(.callout)
                .foregroundStyle(promptInk)
            }
          }
        }
      }.frame(minHeight: 38)
    }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
      #if os(iOS)
        .foregroundStyle(promptInk)
        .background(Color.primary, in: RoundedRectangle(cornerRadius: PhoneTheme.radius))
      #else
      .foregroundStyle(.white)
      .background(
        LinearGradient(
          colors: [
            Color(red: 0.08, green: 0.25, blue: 0.27), Color(red: 0.047, green: 0.117, blue: 0.14),
          ], startPoint: .topLeading, endPoint: .bottomTrailing),
        in: RoundedRectangle(cornerRadius: 21))
      #endif
  }

  private func result(_ sample: VoiceCheck.Reading) -> some View {
    let selected = sample.dictation == s.useDictation
    let errors = sample.errors(for: script)
    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(sample.name.lowercased() + ".").font(.headline)
        Spacer()
        if selected {
          Label("selected.", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(
            accent)
        } else {
          Button("use.") {
            s.useDictation = sample.dictation
            s.needsPreparation = false
          }.buttonStyle(.bordered).accessibilityLabel("use \(sample.name.lowercased()).")
        }
      }
      stage("heard", sample.raw, edits: errors.raw, ms: sample.recognitionMs)
      Divider()
      stage(
        CleanupEngine.label(sample.engine), sample.text, edits: errors.final, ms: sample.cleanupMs)
    }.frame(maxWidth: .infinity, alignment: .leading).padding(15)
      #if os(iOS)
        .background(PhoneTheme.card, in: RoundedRectangle(cornerRadius: PhoneTheme.radius))
      #else
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? Color.teal : Color.clear))
      #endif
  }

  private func stage(_ title: String, _ text: String, edits: Int, ms: Int) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("\(title) · \(edits) word edits · \(ms) ms.").font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
      Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
  }

  private func rate(_ fraction: Double) -> String {
    fraction.formatted(.percent.precision(.fractionLength(1)))
  }

  private func summary(_ report: VoiceCheck.Report, json: String) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      DisclosureGroup("paired results.", isExpanded: $showSummary) {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(report.results) { score in
            VStack(alignment: .leading, spacing: 5) {
              Text(score.recognizer.lowercased() + ".").fontWeight(.semibold)
              LabeledContent("speech word error.", value: rate(score.rawWER))
              LabeledContent(
                "before → after cleanup.",
                value: rate(score.beforeCleanupWER) + " → " + rate(score.finalWER))
              LabeledContent("final token error.", value: rate(score.strictError))
              LabeledContent("median speech time.", value: "\(score.recognitionMedianMs) ms")
              LabeledContent("median cleanup time.", value: "\(score.cleanupMedianMs) ms")
            }.monospacedDigit()
          }
          if let memory = report.highestCompletionMiB {
            LabeledContent("highest memory after a take.", value: "\(Int(memory.rounded())) MiB")
          }
          Text(
            "\(report.attempts) takes · \(report.failures) incomplete. only the latest take for each prompt counts. both recognizers must finish."
          ).font(.caption).foregroundStyle(.secondary)
          Text(
            "speech uses the words you read. before and after use the same expected text. token error includes case and punctuation. lower is better. this is a short scripted check."
          ).font(.caption).foregroundStyle(.secondary)
        }.font(.callout).padding(.top, 8)
      }
      HStack {
        ShareLink(item: json) { Label("share scores.", systemImage: "square.and.arrow.up") }
        Spacer()
        Button("reset.") {
          s.resetCheck()
          showSummary = false
        }
      }
      Text("only aggregate scores, timings, memory and model counts are shared.").font(.caption)
        .foregroundStyle(.secondary)
    }
  }
}
