import AVFoundation
import SwiftUI

struct Notebook: View {
  @EnvironmentObject private var s: Studio
  @State private var selected: Note?
  @State private var deleting: Note?
  @State private var oldestFirst = false
  #if os(macOS)
    @State private var search = ""
    @State private var searching = false
    private let deleteTitle = "delete this note?"
    @ScaledMetric(relativeTo: .title) private var headlineSize: CGFloat = 32
    private let inset: CGFloat = 30
    private let controlSize: CGFloat = 32
  #else
    @State private var query: String?
    private let deleteTitle = "delete this note."
    var open: (SectionID) -> Void
  #endif

  var body: some View {
    page
      .sheet(item: $selected) { note in Editor(note: note) }
      .alert(
        deleteTitle,
        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
        presenting: deleting
      ) { note in
        Button("cancel.", role: .cancel) {}
        Button("delete.", role: .destructive) { delete(note) }
      } message: { note in
        Text(note.headline)
      }
  }

  #if os(macOS)
  private var page: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        header.padding(.bottom, 22)
        banner
        controls.padding(.top, 26)
        if searching {
          NoteSearchField(search: $search).padding(.top, 10)
        }
        Divider().padding(.top, 9).padding(.bottom, 16)
        recents
      }
      .frame(maxWidth: 790)
      .padding(inset)
      .frame(maxWidth: .infinity)
    }
  }

  private var header: some View {
    HStack(spacing: 14) {
      Text("scratchpad.").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
      Spacer(minLength: 0)
      ScratchpadShortcutButton()
    }
  }

  private var banner: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("a place for quick thoughts.")
        .font(.system(size: headlineSize, weight: .medium, design: .serif))
        .fixedSize(horizontal: false, vertical: true)
      Text("jot down an idea or say it out loud.")
        .foregroundStyle(.white.opacity(0.88))
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 10) { bannerActions }.fixedSize()
        VStack(alignment: .leading, spacing: 10) { bannerActions }
      }
      .buttonStyle(.plain)
      .font(.callout.weight(.semibold))
      .padding(.top, 11)
      if s.language == .automatic, s.needsPreparation {
        Text(SpeechLanguagePicker.automaticSetup).font(.caption)
      }
    }
    .foregroundStyle(.white)
    .padding(inset)
    .frame(maxWidth: .infinity, minHeight: 190, alignment: .leading)
    .background {
      GeometryReader { geo in
        Image("desk-banner")
          .resizable().scaledToFill()
          .frame(width: geo.size.width, height: geo.size.height, alignment: .trailing)
          .clipped()
          .overlay {
            LinearGradient(
              colors: [
                .black.opacity(0.8), .black.opacity(0.57),
                .black.opacity(geo.size.width < 500 ? 0.35 : 0.05),
              ],
              startPoint: .leading, endPoint: .trailing)
          }
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 17))
  }

  @ViewBuilder private var bannerActions: some View {
    Button {
      selected = Note(body: "")
    } label: {
      Text("start new note.")
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(minHeight: controlSize)
        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.18)))
    }
    let recording = s.active == .note
    let prepare =
      s.needsPreparation || AVCaptureDevice.authorizationStatus(for: .audio) != .authorized
    Button {
      let start = recording ? s.started : nil
      Task {
        guard !s.busy, s.comparisonID == nil else { return }
        if let start {
          guard s.active == .note && s.started == start else { return }
        } else {
          guard s.active == nil else { return }
          if prepare {
            await s.prepare()
            return
          }
        }
        await s.toggle(.note)
      }
    } label: {
      HStack(spacing: 6) {
        if recording {
          Image(systemName: "stop.fill").foregroundStyle(.white)
          Text("finish.")
          Text(s.started, style: .timer).monospacedDigit().fixedSize()
        } else if prepare {
          Label("prepare speech.", systemImage: "arrow.down.circle")
        } else {
          Label("dictate new note.", systemImage: "mic.fill")
        }
      }
      .padding(.horizontal, 12).padding(.vertical, 10)
      .frame(minHeight: controlSize)
      .background(.black.opacity(0.38), in: RoundedRectangle(cornerRadius: 9))
    }
    .disabled(s.busy || s.comparisonID != nil || (s.active != nil && !recording))
  }

  private var controls: some View {
    HStack(spacing: 6) {
      Text("recents.").font(.title2.bold()).accessibilityAddTraits(.isHeader)
      Spacer(minLength: 0)
      Button {
        searching.toggle()
        if !searching { search = "" }
      } label: {
        Image(systemName: searching ? "xmark" : "magnifyingglass")
          .frame(width: controlSize, height: controlSize).contentShape(Rectangle())
      }
      .accessibilityLabel(searching ? "close search." : "search notes.")
      .help(searching ? "close search." : "search notes.")
      Button {
        selected = Note(body: "")
      } label: {
        Image(systemName: "plus").frame(width: controlSize, height: controlSize).contentShape(
          Rectangle())
      }
      .accessibilityLabel("new note.").help("new note.")
      Menu {
        Picker("sort by date modified.", selection: $oldestFirst) {
          Text("newest first.").tag(false)
          Text("oldest first.").tag(true)
        }
      } label: {
        Image(systemName: "arrow.up.arrow.down").frame(width: controlSize, height: controlSize)
      }
      .menuIndicator(.hidden).accessibilityLabel("sort notes.").help("sort notes.")
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder private var recents: some View {
    let notes = Note.recents(s.db.notes, query: search)
    if notes.isEmpty {
      if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        ContentUnavailableView(
          "no notes yet.", systemImage: "note.text",
          description: Text("your typed and dictated notes will appear here."))
      } else {
        ContentUnavailableView(
          "no results for “\(search)”.", systemImage: "magnifyingglass",
          description: Text("check the spelling or try a new search."))
      }
    } else {
      LazyVStack(spacing: 12) {
        ForEach(oldestFirst ? Array(notes.reversed()) : notes) { note in
          card(note)
        }
      }
    }
  }

  private func card(_ note: Note) -> some View {
    let shape = RoundedRectangle(cornerRadius: 14)
    return Button {
      selected = note
    } label: {
      VStack(alignment: .leading, spacing: 8) {
        Text(note.headline).font(.headline).lineLimit(2).padding(.trailing, 32)
        let preview = note.preview
        if !preview.isEmpty {
          Text(preview).lineSpacing(3).lineLimit(3).foregroundStyle(.secondary)
        }
        HStack {
          Text(note.modified, style: .date)
          Spacer()
          Text(note.modified, style: .time)
        }
        .font(.caption).foregroundStyle(.secondary).padding(.top, 10)
      }
      .padding(18)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.primary.opacity(0.03), in: shape)
      .overlay(shape.strokeBorder(Color.primary.opacity(0.10)))
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .contextMenu { actions(note) }
    .overlay(alignment: .topTrailing) {
      Menu {
        actions(note)
      } label: {
        Image(systemName: "ellipsis").frame(width: controlSize, height: controlSize)
      }
      .menuIndicator(.hidden).buttonStyle(.plain).foregroundStyle(.secondary)
      .padding(25 - controlSize / 2).accessibilityLabel("note actions.")
    }
  }

  #else
  private var page: some View {
    var notes = Note.recents(s.db.notes, query: query ?? "")
    if oldestFirst { notes.reverse() }
    return VStack(spacing: 0) {
      NotesHeader(title: "scratchpad.", open: open, query: $query, oldestFirst: $oldestFirst) {
        Button { selected = Note(body: "") } label: { RoundIcon(symbol: "plus") }
          .accessibilityLabel("new note.")
      }
      List {
        if notes.isEmpty {
          if hasSearch(query) {
            NoMatchingNotes().listRow()
          } else {
            VStack(spacing: 16) {
              NotePrompt(
                symbol: "square.and.pencil", title: "a little room to think.",
                detail: "write a note here or say it in notetaker. both land on this page.")
              Button { selected = Note(body: "") } label: {
                Label("write a note.", systemImage: "pencil").font(.headline)
                  .padding(.horizontal, 18).frame(minHeight: 44)
                  .foregroundStyle(PhoneTheme.card).background(Color.primary, in: Capsule())
              }
              .buttonStyle(.plain)
              Button { s.section = .history } label: {
                Label("open notetaker.", systemImage: "waveform").foregroundStyle(Color.primary)
              }
              .buttonStyle(.plain).font(.subheadline.weight(.medium))
            }
            .padding(.vertical, 24).listRow()
          }
        }
        ForEach(noteDays(notes, date: \.modified), id: \.date) { day in
          Section {
            ForEach(day.items) { note in
              card(note).listRow()
                .swipeActions {
                  Button("delete.", systemImage: "trash") { deleting = note }.tint(.gray)
                }
            }
          } header: {
            NoteDayHeading(date: day.date)
              .listRowInsets(EdgeInsets(top: 8, leading: PhoneTheme.inset, bottom: 4, trailing: PhoneTheme.inset))
          }
        }
      }
      .listStyle(.grouped)
      .listSectionSpacing(6)
      .scrollDismissesKeyboard(.interactively)
      .scrollContentBackground(.hidden)
      .frame(maxWidth: 780)
      .frame(maxWidth: .infinity)
    }
    .background(PhoneTheme.paper.ignoresSafeArea())
  }

  private func card(_ note: Note) -> some View {
    let shape = RoundedRectangle(cornerRadius: PhoneTheme.radius, style: .continuous)
    return Button {
      selected = note
    } label: {
      VStack(alignment: .leading, spacing: 5) {
        Text(note.headline).font(.body.bold()).lineLimit(1)
        let preview = note.preview
        if !preview.isEmpty {
          Text(preview).font(.subheadline).lineLimit(1).foregroundStyle(.secondary)
        }
        Text(note.modified.formatted(date: .omitted, time: .shortened).lowercased())
          .font(.caption).foregroundStyle(.secondary).padding(.top, 6)
      }
      .foregroundStyle(Color.primary)
      .padding(PhoneTheme.inset)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(PhoneTheme.card, in: shape)
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .contentShape(.contextMenuPreview, shape)
    .contextMenu { actions(note) }
  }
  #endif

  @ViewBuilder private func actions(_ note: Note) -> some View {
    CopyText(text: note.body)
    Button(role: .destructive) {
      deleting = note
    } label: {
      Label("delete.", systemImage: "trash")
    }
  }

  private func delete(_ note: Note) {
    guard let i = s.db.notes.firstIndex(where: { $0.id == note.id && !$0.deleted }) else { return }
    guard s.db.notes[i].revision == note.revision else {
      s.status = "this note changed. review the latest version before deleting it."
      return
    }
    s.db.notes[i].update("", delete: true)
    s.save()
  }
}

private struct NoteSearchField: View {
  @Binding var search: String
  @FocusState private var focused: Bool

  var body: some View {
    HStack {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField("search notes.", text: $search).textFieldStyle(.plain)
        .focused($focused).onAppear { focused = true }
      if !search.isEmpty {
        Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
          .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("clear search.")
      }
    }
    .padding(11)
    #if os(iOS)
      .background(PhoneTheme.card, in: Capsule())
    #else
      .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    #endif
  }
}

#if os(iOS)
  extension View {
    fileprivate func listRow() -> some View {
      listRowInsets(EdgeInsets(top: 5, leading: PhoneTheme.inset, bottom: 5, trailing: PhoneTheme.inset))
        .listRowSeparator(.hidden).listRowBackground(Color.clear)
    }
  }

  private struct NotesHeader<Actions: View>: View {
    let title: String
    let open: (SectionID) -> Void
    @Binding var query: String?
    var oldestFirst: Binding<Bool>? = nil
    @ViewBuilder var actions: Actions

    var body: some View {
      PhoneHeader(title: title, open: open, oldestFirst: oldestFirst) {
        Button { query = query == nil ? "" : nil } label: {
          RoundIcon(symbol: query == nil ? "magnifyingglass" : "xmark")
        }
        .accessibilityLabel(query == nil ? "search notes." : "close search.")
        actions
      }
      if let search = Binding($query) {
        NoteSearchField(search: search)
          .padding(.horizontal, PhoneTheme.inset).padding(.bottom, 8)
      }
    }
  }

  private func hasSearch(_ query: String?) -> Bool {
    !(query ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private struct NoMatchingNotes: View {
    var body: some View {
      ContentUnavailableView(
        "no matching notes.", systemImage: "magnifyingglass",
        description: Text("try another word or clear the search."))
    }
  }

  private struct NotePrompt: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
      VStack(spacing: 12) {
        Image(systemName: symbol).font(.system(size: 34, weight: .medium))
          .frame(width: 74, height: 82)
          .background(PhoneTheme.card, in: RoundedRectangle(cornerRadius: 14))
          .rotationEffect(.degrees(7))
          .background(
            RoundedRectangle(cornerRadius: 14).fill(PhoneTheme.wash).rotationEffect(.degrees(-9))
          )
          .padding(.bottom, 10).accessibilityHidden(true)
        Text(title).font(.system(.title, design: .serif)).accessibilityAddTraits(.isHeader)
        Text(detail).font(.callout).foregroundStyle(.secondary).frame(maxWidth: 290)
      }
      .multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }
  }

  // Both sources are already ordered. Keep their order, including scratchpad's oldest-first sort.
  private func noteDays<Item>(_ items: [Item], date: KeyPath<Item, Date>) -> [(date: Date, items: [Item])] {
    let calendar = Calendar.current
    var days: [(date: Date, items: [Item])] = []
    for item in items {
      let day = calendar.startOfDay(for: item[keyPath: date])
      if days.last?.date == day {
        days[days.count - 1].items.append(item)
      } else {
        days.append((day, [item]))
      }
    }
    return days
  }

  private struct NoteDayHeading: View {
    let date: Date

    private var title: String {
      let calendar = Calendar.current
      if calendar.isDateInToday(date) { return "today." }
      if calendar.isDateInYesterday(date) { return "yesterday." }
      var format = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
      if !calendar.isDate(date, equalTo: Date(), toGranularity: .year) { format = format.year() }
      return date.formatted(format).lowercased() + "."
    }

    var body: some View {
      Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary.opacity(0.68))
        .textCase(nil).accessibilityAddTraits(.isHeader)
    }
  }

  struct PhoneNotetaker: View {
    @EnvironmentObject private var s: Studio
    @State private var query: String?
    let open: (SectionID) -> Void

    var body: some View {
      VStack(spacing: 0) {
        NotesHeader(title: "notetaker.", open: open, query: $query) {}
        ScrollView {
          VStack(alignment: .leading, spacing: 10) {
            if query == nil { style }
            VoiceNotes(history: s.db.history, notes: s.db.notes, query: query)
          }
          .frame(maxWidth: 780)
          .padding(PhoneTheme.inset)
          .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .contentMargins(.bottom, 96, for: .scrollContent)
        .overlay(alignment: .bottomTrailing) {
          if s.active == nil || s.active == .note {
            NoteRecorder(query: $query).padding(PhoneTheme.inset)
          }
        }
      }
      .background(PhoneTheme.paper.ignoresSafeArea())
    }

    private var style: some View {
      Menu {
        SpeechLanguagePicker()
        if s.language.allowsEnglishStyle {
          Picker(s.language == .automatic ? "english style." : "dictation style.", selection: $s.db.style) {
            ForEach(Style.allCases, id: \.self) { Text($0.label).tag($0) }
          }
        }
      } label: {
        HStack(spacing: 12) {
          Image(systemName: "textformat").font(.title3)
            .frame(width: 42, height: 42).background(PhoneTheme.card, in: Circle())
          VStack(alignment: .leading, spacing: 3) {
            let caption = switch s.language {
            case .automatic: "auto. style for english."
            case .english: "dictation style."
            case .arabic, .spanish: "verbatim dictation."
            }
            Text(caption).font(.caption).foregroundStyle(.secondary)
            Text(s.language.allowsEnglishStyle ? s.db.style.label : s.language.label).font(.headline)
          }
          Spacer()
          Image(systemName: "chevron.up.chevron.down").font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(PhoneTheme.inset)
        .background(PhoneTheme.wash, in: RoundedRectangle(cornerRadius: PhoneTheme.radius))
      }
      .buttonStyle(.plain).disabled(s.busy || s.active != nil)
    }
  }

  private struct NoteRecorder: View {
    @EnvironmentObject private var s: Studio
    @Binding var query: String?

    var body: some View {
      let recording = s.active == .note
      let setup = !recording && !s.busy
        && (s.needsPreparation || AVCaptureDevice.authorizationStatus(for: .audio) != .authorized)
      HStack(spacing: 12) {
        if recording {
          HStack(spacing: 10) {
            Meter(level: s.micLevel)
            Text(s.started, style: .timer).font(.body.monospacedDigit()).fixedSize()
            Button { s.cancel() } label: {
              Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .buttonStyle(.plain).accessibilityLabel("cancel recording.")
          }
          .padding(.leading, 16).padding(.trailing, 4).frame(minHeight: 52)
          .background(PhoneTheme.card, in: Capsule())
        }
        Button {
          query = nil
          if setup {
            s.section = .dictate
          } else {
            Task { await s.toggle(.note) }
          }
        } label: {
          HStack(spacing: 12) {
            if setup {
              Text("set up dictation.").font(.subheadline.weight(.medium))
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(PhoneTheme.card, in: Capsule())
            }
            ZStack {
              Circle().fill(Color.primary)
              if s.busy {
                ProgressView().tint(PhoneTheme.card)
              } else {
                Image(systemName: recording ? "stop.fill" : "mic.fill")
                  .font(.system(size: 26, weight: .medium)).foregroundStyle(PhoneTheme.card)
              }
            }.frame(width: 68, height: 68)
          }
        }
        .buttonStyle(.plain).disabled(s.busy)
        .accessibilityLabel(recording ? "stop and save note." : setup ? "set up dictation." : "record a note.")
      }
      .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }
  }

  private struct VoiceNote: Identifiable {
    let entry: Entry
    let note: Note?
    var id: UUID { entry.id }
    var text: String { note?.body ?? entry.text }
  }

  private struct VoiceNotes: View {
    let history: [Entry]
    let notes: [Note]
    let query: String?
    @State private var selected: VoiceNote?

    private var matches: [VoiceNote] {
      // Older recordings don't share an id with their note. Never match by text: typed
      // notes may be identical, and scratchpad edits don't rewrite dictation history.
      let byID = Dictionary(uniqueKeysWithValues: notes.lazy.map { ($0.id, $0) })
      let term = (query ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      return history.compactMap { entry in
        guard entry.destination == "Scratchpad" else { return nil }
        let item = VoiceNote(entry: entry, note: byID[entry.id])
        guard item.note?.deleted != true, term.isEmpty || item.text.localizedStandardContains(term)
        else { return nil }
        return item
      }
    }

    var body: some View {
      let items = matches
      LazyVStack(alignment: .leading, spacing: 10) {
        if items.isEmpty {
          if hasSearch(query) {
            NoMatchingNotes()
          } else {
            NotePrompt(
              symbol: "waveform", title: "say it while it’s fresh.",
              detail: "tap the mic to record a thought. tap stop to save it as text in scratchpad."
            ).padding(.top, 54)
          }
        } else {
          ForEach(noteDays(items, date: \.entry.date), id: \.date) { day in
            NoteDayHeading(date: day.date).padding(.top, 12)
            ForEach(day.items) { item in
              Button { selected = item } label: {
                row(item)
              }
              .buttonStyle(.plain)
              .contextMenu { CopyText(text: item.text) }
            }
          }
        }
      }
      .sheet(item: $selected) { item in
        if let note = item.note {
          Editor(note: note)
        } else {
          transcript(item.entry)
        }
      }
    }

    private func row(_ item: VoiceNote) -> some View {
      HStack(spacing: 12) {
        Image(systemName: "waveform").font(.title3)
          .frame(width: 42, height: 42).background(PhoneTheme.wash, in: Circle())
        VStack(alignment: .leading, spacing: 6) {
          Text(item.text).lineLimit(2).multilineTextAlignment(.leading)
          HStack(spacing: 8) {
            Text(item.entry.date.formatted(date: .omitted, time: .shortened).lowercased())
            if let seconds = item.entry.seconds {
              Text(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))
            }
            if item.note == nil { Text("transcript.") }
          }
          .font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      }
      .padding(PhoneTheme.inset)
      .background(PhoneTheme.card, in: RoundedRectangle(cornerRadius: PhoneTheme.radius))
    }

    private func transcript(_ entry: Entry) -> some View {
      NavigationStack {
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            Text(entry.text).textSelection(.enabled)
            if entry.raw != entry.text {
              DisclosureGroup("original.") {
                Text(entry.raw).textSelection(.enabled).padding(.top, 8)
              }
            }
            CopyText(text: entry.text)
          }
          .frame(maxWidth: .infinity, alignment: .leading).padding(PhoneTheme.inset)
        }
        .navigationTitle("transcript.").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("done.") { selected = nil } }
      }
    }
  }
#endif

struct Editor: View {
  @EnvironmentObject private var s: Studio
  @Environment(\.dismiss) private var dismiss
  @State private var draft: String
  @State private var previous: String?
  @State private var working = false
  @State private var discard = false
  @FocusState private var focused: Bool
  private let note: Note
  #if os(macOS)
    private let discardTitle = "discard your changes?"
    private let placeholder = "write your note…"
  #else
    private let discardTitle = "discard your changes."
    private let placeholder = "write your note."
  #endif

  init(note: Note) {
    self.note = note
    _draft = State(initialValue: note.body)
  }

  private var empty: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  private var conflict: Bool {
    guard let current = s.db.notes.first(where: { $0.id == note.id }) else {
      return !note.body.isEmpty
    }
    return current.deleted || current.revision != note.revision
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Button("cancel.") {
          if draft == note.body { dismiss() } else { discard = true }
        }
        .keyboardShortcut(.cancelAction)
        Spacer()
        CopyText(text: draft).disabled(empty)
          #if os(iOS)
            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
          #endif
        Button(conflict ? "save a copy." : "save.") { save() }
          .buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
          #if os(iOS)
            .tint(Color.primary).foregroundStyle(PhoneTheme.card)
          #endif
          .disabled(working || empty || (draft == note.body && !conflict))
      }
      if conflict {
        Label(
          "this note changed elsewhere. save a copy to keep your edits.", systemImage: "doc.on.doc"
        )
        .font(.callout).foregroundStyle(.secondary)
      } else if !note.body.isEmpty {
        Text("edited \(note.modified.formatted(date: .abbreviated, time: .shortened)).")
          .font(.caption).foregroundStyle(.secondary)
      }
      TextEditor(
        text: Binding(
          get: { draft },
          set: {
            draft = $0
            previous = nil
          })
      )
      .font(.body).lineSpacing(4).focused($focused).disabled(working)
      .scrollContentBackground(.hidden)
      .overlay(alignment: .topLeading) {
        if draft.isEmpty {
          Text(placeholder).foregroundStyle(.secondary)
            .padding(.horizontal, 5).padding(.vertical, 8).allowsHitTesting(false)
        }
      }
      .padding(12)
      #if os(macOS)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.10)))
      #else
        .background(PhoneTheme.card, in: RoundedRectangle(cornerRadius: PhoneTheme.radius))
      #endif
      ViewThatFits(in: .horizontal) {
        HStack {
          styles.fixedSize()
          Spacer()
          rewriteActions.fixedSize()
        }
        VStack(alignment: .leading) {
          styles
          rewriteActions
        }
      }
    }
    .padding(20)
    #if os(macOS)
      .frame(minWidth: 470, idealWidth: 610, minHeight: 360, idealHeight: 480)
    #else
      .background(PhoneTheme.paper.ignoresSafeArea())
    #endif
    .onAppear { focused = note.body.isEmpty }
    .interactiveDismissDisabled(draft != note.body || working)
    .alert(discardTitle, isPresented: $discard) {
      Button("keep editing.", role: .cancel) {}
      Button("discard.", role: .destructive) { dismiss() }
    }
    .task(id: working) {
      guard working else { return }
      let original = draft
      let edited = await SpeechEngine.rewrite(original, style: s.db.style, library: s.db)
      let result = Note.preservingMargins(of: original, around: edited)
      guard !Task.isCancelled else { return }
      if result != original {
        previous = original
        draft = result
      }
      working = false
    }
  }

  private var styles: some View {
    Picker("style.", selection: $s.db.style) {
      ForEach(Style.allCases, id: \.self) { Text($0.label).tag($0) }
    }
    .pickerStyle(.menu).disabled(working)
  }

  private var rewriteActions: some View {
    HStack {
      if working {
        ProgressView().controlSize(.small).accessibilityLabel("rewriting note.")
      }
      if let previous {
        Button("undo.", systemImage: "arrow.uturn.backward") {
          draft = previous
          self.previous = nil
        }
      }
      Button("rewrite.", systemImage: "wand.and.stars") { working = true }
        .disabled(empty)
    }
    .disabled(working)
  }

  private func save() {
    // A sync can edit or delete the original while this sheet is open.
    if let i = s.db.notes.firstIndex(where: { $0.id == note.id }),
      !s.db.notes[i].deleted && s.db.notes[i].revision == note.revision
    {
      s.db.notes[i].update(draft)
    } else {
      s.db.notes.insert(Note(body: draft), at: 0)
    }
    s.save()
    dismiss()
  }
}
