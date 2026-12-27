import AVFoundation
import LocalLLM
import Speech
import SwiftUI

#if os(iOS)
  import UIKit
#else
  import AppKit
#endif

@MainActor final class Studio: ObservableObject {
  typealias Mode = DictationMode
  static let shared = Studio()
  @Published var section: SectionID = .dictate
  @Published var preferences: PreferencesPage = .general
  @Published private(set) var activity = ActivitySummary(Library())
  private var summaryTask: Task<Void, Never>?
  func refreshActivity() {
    summaryTask?.cancel()
    let copy = db
    summaryTask = Task {
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled else { return }
      let result = await Task.detached(priority: .utility) { ActivitySummary(copy) }.value
      if !Task.isCancelled { activity = result }
    }
  }
  func showSettings(_ page: PreferencesPage = .general) {
    preferences = page
    section = .settings
  }
  #if os(macOS)
    var openHome: (() -> Void)?
    // Opens on launch until both permissions that dictation needs are granted.
    @Published var guiding =
      !AXIsProcessTrusted() || AVCaptureDevice.authorizationStatus(for: .audio) != .authorized
    func showSetup() {
      guiding = true
      openHome?()
      NSApp.activate(ignoringOtherApps: true)
    }
    func showScratchpad() {
      section = .notes
      openHome?()
      NSApp.activate(ignoringOtherApps: true)
    }
  #endif
  @Published var db = Library() {
    didSet {
      guard loaded else { return }
      refreshActivity()
      saveTask?.cancel()
      saveTask = Task {
        try? await Task.sleep(for: .milliseconds(250))
        if !Task.isCancelled { save() }
      }
    }
  }
  @Published var language = UserDefaults.standard.string(forKey: "speechLanguage")
    .flatMap(SpeechLanguage.init(rawValue:)) ?? .english {
    didSet {
      guard language != oldValue else { return }
      if armedUntil != nil { cancel(quietly: true) }
      if oldValue != .automatic { previousLanguage = oldValue }
      UserDefaults.standard.set(language.rawValue, forKey: "speechLanguage")
      #if os(iOS)
        Bridge.defaults.set(language.rawValue, forKey: "speechLanguage")
      #endif
      needsPreparation = true
      status = "prepare offline speech for \(language.label)"
    }
  }
  @Published var useDictation = UserDefaults.standard.bool(forKey: "useDictation") {
    didSet {
      UserDefaults.standard.set(useDictation, forKey: "useDictation")
      needsPreparation = true
    }
  }
  @Published var needsPreparation = UserDefaults.standard.bool(forKey: "needsSpeechPreparation") {
    didSet { UserDefaults.standard.set(needsPreparation, forKey: "needsSpeechPreparation") }
  }
  @Published private(set) var voiceCheck = VoiceCheck()
  @Published private(set) var voiceScript = VoiceScript.meeting
  func selectScript(_ prompt: VoiceScript) {
    guard comparisonID != nil, !busy, active == nil else { return }
    voiceScript = prompt
    status = "ready."
  }
  func resetCheck() {
    guard comparisonID != nil, !busy, active == nil else { return }
    voiceCheck.reset()
    selectScript(.meeting)
  }
  @Published private(set) var comparisonID: UUID?
  @Published private(set) var comparisonReady = false
  @Published private(set) var lastCleanup:
    (id: UUID, engine: String, availability: CleanupReadiness?)?
  @Published var stats = SessionMetrics()
  @Published var status = "ready."
  @Published var active: Mode?
  // `active` is set as soon as a recording is asked for; this follows once the mic is open.
  @Published private(set) var capturing = false
  // A stop or release that arrived while the mic was still opening.
  private var stopRequested = false
  @Published var busy = false
  @Published var level: Float = 0
  var micLevel: Float { mic.meter }
  @Published var started = Date()
  @Published var armedUntil: Date? {
    didSet {
      if oldValue != nil && armedUntil == nil { armMinutes = 0 }
    }
  }
  // Keep-alive is opt-in for this session only. One-shot gives the user
  // 30 seconds to return to the keyboard, not 30 seconds after speaking.
  @Published var armMinutes = 0 {
    didSet {
      if armedUntil != nil { armedUntil = Date().addingTimeInterval(armSeconds) }
    }
  }
  private var armSeconds: TimeInterval { armMinutes == 0 ? 30 : TimeInterval(armMinutes * 60) }
  private var idleSample: Task<Void, Never>?
  private var saveTask: Task<Void, Never>?
  private var loaded = false
  private var timer: Timer?
  private let mic = Mic()
  private var requestID = UUID()
  private var currentStyle = Style.veryCasual
  private var previousLanguage = SpeechLanguage.english
  private var host = ""
  private let file = URL.applicationSupportDirectory.appending(path: "FlowLocal/library.json")
  #if os(macOS)
    // Dictation that had nowhere to go, held in the bar until copied, dismissed or replaced.
    // The clipboard is left alone until Copy.
    @Published private(set) var missed: String?
    func copyMissed() {
      guard let missed else { return }
      NSPasteboard.general.clearContents()
      if NSPasteboard.general.setString(missed, forType: .string) {
        self.missed = nil
        status = "copied."
      } else {
        status = "copy failed. open history."
      }
    }
    func dismissMissed() { missed = nil }
    let playback = Playback()
    var target: Target?
    let receiver = Receiver()
  #else
    @Published var keyboardRequested = false
    private var keyboardID = ""
    private var macCleanup: MacCleanup? {
      didSet { oldValue?.cancel() }
    }
    private var deliveringToKeyboard = false
    private var resultExpiry: Date?
    private var background = UIBackgroundTaskIdentifier.invalid
  #endif

  private init() {
    do {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      if FileManager.default.fileExists(atPath: file.path) {
        db = try JSONDecoder().decode(Library.self, from: Data(contentsOf: file))
      }
      loaded = true
      if language == .automatic && !LanguageAssets.installed { needsPreparation = true }
      #if APP_STORE && os(iOS)
        // A local model was the default in personal builds, not consent to send text.
        if db.cleanupSelection == .openWhispr,
          UserDefaults.standard.object(forKey: "preferMacCleanup") as? Bool != true
        {
          db.cleanupSelection = nil
        }
      #else
        // A library saved without an engine choice falls back to Apple Intelligence.
        // Prefer the cleanup model when the user has already installed it.
        if db.cleanupSelection == nil && db.useAI && ModelStore.installed {
          db.cleanup = .openWhispr
        }
      #endif
    } catch {
      status = "library unavailable. \(error.localizedDescription)"
      return
    }
    for url
      in (try? FileManager.default.contentsOfDirectory(
        at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
    where url.lastPathComponent.hasPrefix("Flow-") && url.pathExtension == "caf" {
      try? FileManager.default.removeItem(at: url)
    }
    #if os(macOS)
      do { try receiver.start(self) } catch { status = error.localizedDescription }
      if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { mic.prepare() }
    #else
      // Migrate an existing pairing once. Editing the host field is not consent to
      // send future dictations (or the pairing credential) to a different peer.
      if UserDefaults.standard.string(forKey: "macCleanupHost") == nil {
        UserDefaults.standard.set(Key.read() == nil ? "" : db.host, forKey: "macCleanupHost")
      }
      NotificationCenter.default.addObserver(
        forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
      ) { [weak self] _ in
        Task { @MainActor in
          if let mode = self?.active { self?.stats.fail(mode, .recording) }
          self?.cancel()
          self?.status = "audio interrupted."
        }
      }
    #endif
    let meterTimer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.tick() }
    }
    RunLoop.main.add(meterTimer, forMode: .common)
    timer = meterTimer
  }
  func persist() throws {
    guard loaded else { throw Problem("library could not load. check storage.") }
    try JSONEncoder().encode(db).write(to: file, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
  }
  func save() { do { try persist() } catch { status = error.localizedDescription } }
  func openComparison() {
    guard loaded else {
      status = "library unavailable. check device storage."
      return
    }
    guard !busy, active == nil, armedUntil == nil, comparisonID == nil else { return }
    comparisonID = UUID()
    comparisonReady = false
    voiceCheck.reset()
    voiceScript = .meeting
    status = "ready."
  }

  func closeComparison() {
    if active == .comparison { cancel() }
    voiceCheck.reset()
    voiceScript = .meeting
    comparisonReady = false
    comparisonID = nil
    status = busy ? "finishing speech test…" : "ready."
  }

  func interruptComparison() {
    guard comparisonID != nil else { return }
    if active == .comparison {
      cancel()
    } else if busy && comparisonReady {
      // Discard this take if the OS could suspend a timed stage. Previous
      // results stay available when the user returns to the sheet.
      comparisonID = UUID()
      status = "test interrupted. record again to time this prompt."
    }
  }

  func prepareComparison() async {
    guard let id = comparisonID, !busy, active == nil else { return }
    busy = true
    status = "checking microphone…"
    defer {
      busy = false
      if comparisonID != id { status = "ready." }
    }
    do {
      guard await AVCaptureDevice.requestAccess(for: .audio) else {
        throw Problem("enable microphone access in settings.")
      }
      for dictation in [false, true] {
        guard comparisonID == id else { return }
        status = dictation ? "preparing dictation…" : "preparing speechtranscriber…"
        try await SpeechEngine.install(dictation: dictation)
      }
      guard comparisonID == id else { return }
      comparisonReady = true
      needsPreparation = false
      status = "ready."
    } catch {
      if comparisonID == id { status = error.localizedDescription }
    }
  }

  private func compare(_ recording: URL) async {
    guard let id = comparisonID else { return }
    let script = voiceScript
    let library = db
    let vocabulary = library.vocabulary(for: script.style)
    var failures = [String]()
    var needsSetup = false
    let results = await VoiceCheck.measure(
      order: voiceCheck.order, current: { self.comparisonID == id },
      recognize: { dictation in
        self.status =
          dictation ? "recognizing with dictation…" : "recognizing with speechtranscriber…"
        do {
          return try await SpeechEngine.recognize(
            recording, dictation: dictation, vocabulary: vocabulary)
        } catch {
          let empty = error as? SpeechEngine.EmptyInput
          let reason = empty?.errorDescription ?? (error as? Problem)?.errorDescription
          let name = dictation ? "dictation" : "speechtranscriber"
          failures.append(name + " · " + (reason ?? "speech recognition failed."))
          if empty == nil { needsSetup = true }
          throw error
        }
      },
      recognitionFinished: { try? FileManager.default.removeItem(at: recording) },
      clean: { raw in
        self.status = "checking text cleanup…"
        let output = await SpeechEngine.rewriteMeasured(
          raw, style: script.style, library: library)
        return (output.text, output.engine)
      })
    guard comparisonID == id, let results else { return }
    voiceCheck.record(script, results, footprint: SessionMetrics.footprintMiB())
    if results.count == 2 {
      status = "ready."
    } else {
      comparisonReady = !needsSetup
      let suggestion = needsSetup ? "prepare both models and retry." : "retry this prompt."
      status = (failures + [suggestion]).joined(separator: " ")
    }
  }

  func prepare() async {
    guard !busy, active == nil, comparisonID == nil else { return }
    busy = true
    defer { busy = false }
    do {
      guard await AVCaptureDevice.requestAccess(for: .audio) else {
        throw Problem("enable microphone in settings.")
      }
      if language == .automatic {
        guard AssetInventory.maximumReservedLocales >= SpeechLanguage.spoken.count else {
          throw Problem("not enough offline language slots. choose one spoken language.")
        }
        for spoken in SpeechLanguage.spoken {
          status = "preparing offline speech: \(spoken.label)"
          try await SpeechEngine.install(dictation: useDictation, language: spoken)
        }
        status = "preparing language detection…"
        try await LanguageAssets.install()
      } else {
        status = "preparing offline speech: \(language.label)"
        try await SpeechEngine.install(dictation: useDictation, language: language)
      }
      needsPreparation = false
      status = "speech ready offline."
    } catch {
      needsPreparation = true
      status = error.localizedDescription
    }
  }
  private func tick() {
    if capturing {
      #if os(macOS)
        playback.refresh()
      #endif
      level = mic.meter
      if !mic.running {
        if let mode = active { stats.fail(mode, .recording) }
        cancel()
        status = "microphone disconnected."
        return
      }
      if Date().timeIntervalSince(started) >= (active == .comparison ? 30 : 540) {
        Task { await finish() }
        return
      }
    }
    #if os(iOS)
      if let expiry = resultExpiry, expiry < Date() {
        Bridge.defaults.removeObject(forKey: "result")
        resultExpiry = nil
      }
      // Transcription outlives the mic. Keep the keyboard waiting for its
      // result without advertising a new recording session.
      if deliveringToKeyboard {
        publishKeyboardState()
        return
      }
      if let expiry = armedUntil {
        guard mic.running else {
          mic.close()
          armedUntil = nil
          Bridge.defaults.removeObject(forKey: "beat")
          status = "microphone disconnected."
          return
        }
        if active == nil && !busy && (expiry < Date() || needsPreparation) {
          cancel()
          return
        }
        publishKeyboardState()
        guard !busy, let packet = Bridge.take("cmd"), abs(packet.date.timeIntervalSinceNow) < 3
        else { return }
        if packet.value == "mic:0", active == nil {
          cancel()
        } else if active == nil, packet.value.hasPrefix("mic:"),
          let minutes = Int(packet.value.dropFirst(4)), [5, 15, 60].contains(minutes)
        {
          armMinutes = minutes
        } else if packet.value == "start", active == nil {
          keyboardID = packet.id
          if language.allowsEnglishStyle, let style = Style(rawValue: packet.style) { db.style = style }
          Task { await toggle(.keyboard) }
        } else if packet.id == keyboardID, active == .keyboard {
          if packet.value == "cancel" {
            if armMinutes == 0 {
              cancel()
            } else {
              discardDictation()
            }
          } else if packet.value == "stop" {
            Task { await finish() }
          }
        }
      }
    #endif
  }
  func arm() throws {
    guard active == nil, !busy, comparisonID == nil else { return }
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
      throw Problem("prepare offline speech in settings first.")
    }
    try mic.warm()
    armedUntil = Date().addingTimeInterval(armSeconds)
    status = armMinutes == 0 ? "keyboard ready for one recording." : "keyboard ready."
  }
  // `quietly` discards an accidental tap without a message.
  func cancel(quietly: Bool = false) {
    guard !busy else { return }
    #if os(macOS)
      playback.end()
      Shortcuts.shared.resetPress()
    #endif
    mic.close()
    level = 0
    active = nil
    capturing = false
    armedUntil = nil
    status = quietly ? "ready." : "stopped."
    #if os(iOS)
      macCleanup = nil
      Bridge.defaults.removeObject(forKey: "beat")
    #endif
  }
  func toggle(_ mode: Mode) async {
    guard !busy, loaded else { return }
    if mode == .comparison {
      guard comparisonID != nil, comparisonReady else { return }
    } else if comparisonID != nil {
      return
    }
    if active == mode {
      if capturing { await finish() } else { stopRequested = true }
      return
    }
    guard active == nil else { return }
    guard !needsPreparation else {
      status = "prepare offline speech for \(language.label)"
      return
    }
    busy = true
    idleSample?.cancel()
    requestID = UUID()
    let session = requestID
    stopRequested = false
    currentStyle = language.allowsEnglishStyle ? db.style : .verbatim
    host = db.host
    do {
      guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
        throw Problem("prepare speech in settings first.")
      }
      // Comparison needs the saved file for both recognizers.
      func recognizer() -> LiveSpeech? {
        mode == .comparison
          ? nil
          : LiveSpeech(
            dictation: useDictation, vocabulary: db.vocabulary(for: currentStyle),
            language: language, previous: previousLanguage)
      }
      #if os(macOS)
        if mode == .cursor {
          do {
            target = try Target.get(local: true)
          } catch {
            // Nowhere to type: record anyway and offer the text in the bar. Without
            // Accessibility, stop here so the setup guide opens.
            guard AXIsProcessTrusted() else { throw error }
            target = nil
          }
          if language.allowsEnglishStyle, let name = target?.bundle {
            currentStyle = db.appStyles[name] ?? db.style
          }
        }
      #else
        if mode == .remote {
          status = "checking mac cursor…"
          let reply = try await Client.shared.send(Wire(action: .begin, id: requestID), host: host)
          guard reply.ok else { throw Problem(reply.message) }
        }
      #endif
      #if os(macOS)
        playback.begin()
        // The bar takes its recording shape now, while the mic opens off the main thread.
        active = mode
        started = Date()
        busy = false
        try await mic.start(live: recognizer())
        // Cancelled while opening. cancel() already queued the close behind this start.
        guard session == requestID, active == mode else { return }
      #else
        try mic.start(live: recognizer())
        active = mode
        started = Date()
        busy = false
      #endif
      capturing = true
      status = "listening."
      // Overlap the capability check with recording. No text exists at this point.
      #if os(iOS)
        if mode != .comparison, language.allowsEnglishStyle,
          OpenWhispr.canUseMac(style: currentStyle, library: db)
        {
          macCleanup = MacCleanup(host: host, style: currentStyle)
        }
      #endif
      #if !APP_STORE || !os(iOS)
        if mode != .comparison && language == .english { warmCleanup() }
      #endif
      #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
      #endif
      if stopRequested { await finish() }
    } catch {
      // A recording cancelled while the mic was opening has nothing left to report.
      guard session == requestID, busy || active == mode else { return }
      active = nil
      busy = false
      stats.fail(mode, .setup)
      mic.close()
      #if os(macOS)
        playback.end()
      #else
        Bridge.defaults.removeObject(forKey: "beat")
      #endif
      armedUntil = nil
      status = error.localizedDescription
      #if os(macOS)
        if mode == .cursor
          && (!AXIsProcessTrusted()
            || AVCaptureDevice.authorizationStatus(for: .audio) != .authorized)
        {
          showSetup()
        }
      #endif
    }
  }
  #if !APP_STORE || !os(iOS)
    private func warmCleanup() {
      #if os(iOS)
        guard macCleanup == nil else { return }
      #endif
      guard currentStyle != .verbatim, db.cleanupEngine(for: currentStyle) == .openWhispr,
        ModelStore.installed
      else { return }
      Task { await LocalDecoder.shared.warm(model: ModelStore.file) }
    }
  #endif
  private func finish() async {
    guard !busy, let mode = active else { return }
    active = nil
    capturing = false
    busy = true
    status = "transcribing…"
    #if os(macOS)
      if mode != .comparison { missed = nil }
    #endif
    #if os(iOS)
      deliveringToKeyboard = mode == .keyboard
      if deliveringToKeyboard { publishKeyboardState() }
      background = UIApplication.shared.beginBackgroundTask { [weak self] in
        Task { @MainActor in self?.endBackground() }
      }
    #endif
    defer {
      busy = false
      if mode == .comparison && comparisonID == nil { status = "ready." }
      #if os(iOS)
        macCleanup = nil
        if deliveringToKeyboard {
          deliveringToKeyboard = false
          if armedUntil == nil { Bridge.defaults.removeObject(forKey: "beat") }
        }
        endBackground()
      #endif
    }
    let stop = ProcessInfo.processInfo.systemUptime
    let capture = mic.finish()
    level = 0
    #if os(macOS)
      // Unmute before queueing the engine stop, so these calls don't wait on Core Audio behind it.
      playback.end()
      Shortcuts.shared.resetPress()
    #endif
    if armedUntil != nil && armMinutes > 0 {
      armedUntil = Date().addingTimeInterval(armSeconds)
    } else {
      mic.close()
      #if os(iOS)
        if armedUntil != nil {
          armedUntil = nil
          if !deliveringToKeyboard { Bridge.defaults.removeObject(forKey: "beat") }
        }
      #endif
    }
    guard let capture else {
      stats.fail(mode, .recording)
      status = "recording unavailable."
      return
    }
    let recording = capture.url
    let duration = capture.seconds
    defer { capture.discard() }
    if mode == .comparison {
      await compare(recording)
      return
    }
    #if !APP_STORE || !os(iOS)
      if language == .english { warmCleanup() }
    #endif
    var stage = SessionMetrics.Failure.recognition
    do {
      guard let live = capture.live else { throw Problem("speech recognizer unavailable.") }
      let (spoken, heard) = try await live.result()
      if spoken != .english { currentStyle = .verbatim }
      let raw: String
      if let heard {
        raw = heard
      } else {
        raw = try await SpeechEngine.recognize(
          recording, dictation: useDictation, vocabulary: db.vocabulary(for: currentStyle),
          language: spoken)
      }
      previousLanguage = spoken
      let transcribed = ProcessInfo.processInfo.systemUptime
      status = spoken == .english ? "cleaning…" : "saving…"
      // Reserve time to persist the entry and hand it off before iOS suspends the host.
      let deadline: TimeInterval
      var candidate: OpenWhispr.MacCandidate?
      #if os(iOS)
        let remaining = UIApplication.shared.backgroundTimeRemaining
        deadline = transcribed + max(0, remaining - 8)
        if spoken == .english, host == db.host, let macCleanup {
          candidate = { await macCleanup.candidate($0, deadline: deadline) }
        }
      #else
        deadline = .infinity
      #endif
      let (text, engine, availability) = await SpeechEngine.rewriteMeasured(
        raw, style: currentStyle, library: db, deadline: deadline, language: spoken, mac: candidate)
      let cleaned = ProcessInfo.processInfo.systemUptime
      var entry = Entry(
        id: requestID, raw: raw, text: text, pending: mode == .remote,
        dictatedStyle: currentStyle, seconds: duration, cleanupEngine: engine)
      if mode == .note { entry.destination = "Scratchpad" }
      if mode == .keyboard { entry.destination = "Keyboard" }
      if mode == .clipboard { entry.destination = "Clipboard" }
      if mode == .remote { entry.destination = "Send to Mac" }
      lastCleanup = (entry.id, engine, availability)
      db.history.insert(entry, at: 0)
      stage = .storage
      if mode == .remote { try persist() }
      status = "saved in history."
      if mode == .note {
        // Link the editable note to its recording even after its text changes.
        db.notes.insert(Note(id: entry.id, body: text), at: 0)
        try persist()
        status = "saved to scratchpad."
      }
      stage = .delivery
      var acknowledged: TimeInterval?
      #if os(macOS)
        if mode == .cursor {
          if let target {
            do {
              try await target.insert(text)
              if UserDefaults.standard.object(forKey: "recordAppNames") as? Bool != false,
                let name = NSRunningApplication(processIdentifier: target.pid)?.localizedName,
                let index = db.history.firstIndex(where: { $0.id == entry.id })
              {
                db.history[index].destination = name
              }
              status = "inserted."
            } catch {
              stats.fail(mode, .delivery)
              save()
              missed = text
              status = error.localizedDescription
              return
            }
          } else {
            missed = text
          }
        }
      #else
        if mode == .clipboard {
          // The pasteboard refuses writes from the background.
          try persist()
          if UIApplication.shared.applicationState != .background {
            UIPasteboard.general.string = text
            status = "copied to clipboard."
          }
        } else if mode == .keyboard {
          Bridge.send(Packet(id: keyboardID, value: text), "result")
          resultExpiry = Date().addingTimeInterval(30)
        } else if mode == .remote {
          acknowledged = try await deliver(entry, to: host, retry: false)
        }
      #endif
      let done = acknowledged ?? ProcessInfo.processInfo.systemUptime
      let result = RunStats(
        engine: engine, speech: transcribed - stop, cleanup: cleaned - transcribed,
        delivery: done - cleaned, total: done - stop)
      if mode == .cursor || mode == .keyboard { save() }
      stats.complete(mode, result, audio: duration, footprint: SessionMetrics.footprintMiB())
      let completed = ProcessInfo.processInfo.systemUptime
      idleSample = Task { [weak self] in
        do { try await Task.sleep(for: .seconds(60)) } catch { return }
        guard let self, !Task.isCancelled, active == nil, !busy else { return }
        stats.recordIdle(
          SessionMetrics.footprintMiB(), elapsed: ProcessInfo.processInfo.systemUptime - completed)
      }
    } catch {
      stats.fail(mode, stage)
      status = error.localizedDescription
    }
  }
  #if os(iOS)
    private func publishKeyboardState() {
      Bridge.defaults.set(
        active == .keyboard ? "Recording" : (busy || active != nil ? "Busy" : "Ready"),
        forKey: "state")
      Bridge.defaults.set(Date().timeIntervalSince1970, forKey: "beat")
    }

    // Both the keyboard URL and the dictate tab need permission and offline speech.
    func armForKeyboard() async -> String? {
      guard loaded else { return "library unavailable. check device storage." }
      let occupied = "finish the current recording, speech test or other task, then try again."
      guard !busy, active == nil, comparisonID == nil else { return occupied }
      if armedUntil == nil || needsPreparation {
        status = "checking microphone…"
        await prepare()
      }
      switch AVCaptureDevice.authorizationStatus(for: .audio) {
      case .authorized: break
      case .denied: return "allow microphone access in iphone settings, then tap enable again."
      case .restricted: return "microphone access is restricted. check your device restrictions."
      default: return "microphone access is unavailable. check iphone settings."
      }
      guard !needsPreparation else { return status }
      // The permission callback can arrive before iOS dismisses the prompt.
      if UIApplication.shared.applicationState == .inactive {
        let activations = NotificationCenter.default.notifications(
          named: UIApplication.didBecomeActiveNotification)
        for await _ in activations.map({ _ in () }) { break }
      }
      guard !busy, active == nil, comparisonID == nil else { return occupied }
      guard !Task.isCancelled, UIApplication.shared.applicationState == .active else {
        return "keep microphonia in front and try again."
      }
      do {
        try arm()
        guard mic.running else { throw Problem("microphone unavailable.") }
        publishKeyboardState()
        return nil
      } catch {
        cancel()
        status = error.localizedDescription
        return status
      }
    }
    // Cancelling on the keyboard drops the recording and keeps the mic ready for the next one.
    private func discardDictation() {
      macCleanup = nil
      mic.finish()?.discard()
      active = nil
      capturing = false
      level = 0
      armedUntil = Date().addingTimeInterval(armSeconds)
      status = "cancelled."
    }
    private func endBackground() {
      if background != .invalid {
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
      }
    }
    @discardableResult
    func deliver(_ entry: Entry, to destination: String, retry: Bool) async throws -> TimeInterval {
      if retry {
        let r = try await Client.shared.send(Wire(action: .begin, id: entry.id), host: destination)
        guard r.ok else { throw Problem(r.message) }
      }
      let reply = try await Client.shared.send(
        Wire(action: .insert, id: entry.id, text: entry.text), host: destination)
      guard reply.ok else { throw Problem(reply.message) }
      let acknowledged = ProcessInfo.processInfo.systemUptime
      if let i = db.history.firstIndex(where: { $0.id == entry.id }) {
        db.history[i].pending = false
      }
      status = reply.message
      save()
      return acknowledged
    }
    private var syncing = false
    func sync() async throws {
      guard !syncing else { return }
      syncing = true
      defer { syncing = false }
      let sent = Dictionary(uniqueKeysWithValues: db.notes.map { ($0.id, $0.revision) })
      let key = "baseline-" + db.host
      let base =
        UserDefaults.standard.data(forKey: key).flatMap {
          try? JSONDecoder().decode([UUID: UUID].self, from: $0)
        } ?? [:]
      let reply = try await Client.shared.send(
        Wire(action: .sync, notes: db.notes, baseline: base), host: db.host)
      guard reply.ok, let notes = reply.notes else { throw Problem(reply.message) }
      // Keep phone changes made during the round trip, including edits to new notes.
      let changed = Set(db.notes.filter { sent[$0.id] != $0.revision }.map(\.id))
      let safe = notes.filter { !changed.contains($0.id) || $0.revision != sent[$0.id] }
      db.merge(safe, baseline: sent)
      try persist()
      let next = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0.revision) })
      UserDefaults.standard.set(try JSONEncoder().encode(next), forKey: key)
      status = reply.message
    }
  #endif
}
