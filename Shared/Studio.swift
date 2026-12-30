import AVFoundation
import LocalLLM
import Speech
import SwiftUI

#if os(iOS)
  import ActivityKit
  import Network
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
    #if os(iOS)
      importKeyboardHistory()
    #endif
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
        syncKeyboardSnapshot()
      #endif
      needsPreparation = true
      status = "prepare offline speech for \(language.label)"
    }
  }
  @Published var useDictation = UserDefaults.standard.bool(forKey: "useDictation") {
    didSet {
      UserDefaults.standard.set(useDictation, forKey: "useDictation")
      needsPreparation = true
      #if os(iOS)
        syncKeyboardSnapshot()
      #endif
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
  static let alwaysReadyMinutes = -1
  var alwaysReady: Bool { armMinutes == Self.alwaysReadyMinutes }
  @Published var armMinutes = 0 {
    didSet {
      if armedUntil != nil { armedUntil = armDeadline }
    }
  }
  private var armDeadline: Date {
    if alwaysReady { return .distantFuture }
    return Date().addingTimeInterval(armMinutes == 0 ? 30 : TimeInterval(armMinutes * 60))
  }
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
    func resetMicAfterWake() {
      if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
        mic.resetAfterWake()
      }
    }
    private func copyToClipboard(_ text: String) {
      NSPasteboard.general.clearContents()
      if NSPasteboard.general.setString(text, forType: .string) {
        status = "copied to clipboard."
      } else {
        status = "saved in history."
      }
    }
    let playback = Playback()
    var target: Target?
    let receiver = Receiver()
  #else
    enum MacConnection: Equatable {
      case unpaired, checking, connected, disconnected(String)
    }
    @Published var keyboardRequested = false
    @Published private(set) var checkingMac = false
    @Published private(set) var macConnection: MacConnection = .unpaired
    private var macCheck: Task<Reply, Error>?
    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "microphonia.network", qos: .utility)
    private var pathRefreshTask: Task<Void, Never>?
    private var keyboardID = ""
    private var keyboardActivity: Activity<RecordingAttributes>?
    private var macCleanup: MacCleanup? {
      didSet { oldValue?.cancel() }
    }
    private var deliveringToKeyboard = false
    private var resultExpiry: Date?
    private var background = UIBackgroundTaskIdentifier.invalid
    private var filterCurrentTake = false
    @Published private(set) var enrolling = false
    @Published private(set) var enrollmentRecording = false
    @Published private(set) var enrollmentMessage = ""
    private var enrollmentTask: Task<Void, Never>?

    func startEnrollment() {
      guard !busy, active == nil, armedUntil == nil, comparisonID == nil else { return }
      busy = true
      enrolling = true
      enrollmentMessage = "checking microphone."
      enrollmentTask = Task {
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        guard !Task.isCancelled else { return }
        guard granted else {
          cancelEnrollment()
          enrollmentMessage = "enable microphone access in settings."
          return
        }
        // The permission prompt may still be dismissing.
        if UIApplication.shared.applicationState == .inactive {
          let activations = NotificationCenter.default.notifications(
            named: UIApplication.didBecomeActiveNotification)
          for await _ in activations.map({ _ in () }) { break }
        }
        guard !Task.isCancelled else { return }
        guard UIApplication.shared.applicationState == .active else {
          cancelEnrollment()
          return
        }
        do {
          try mic.start(live: nil)
        } catch {
          cancelEnrollment()
          enrollmentMessage = "microphone unavailable. try again."
          return
        }
        started = Date()
        enrollmentRecording = true
        enrollmentMessage = "listening."
        do { try await Task.sleep(for: .seconds(12)) } catch { return }
        finishEnrollment()
      }
    }

    func cancelEnrollment() {
      guard enrolling else { return }
      enrollmentTask?.cancel()
      enrollmentTask = nil
      mic.close()
      enrollmentRecording = false
      enrolling = false
      busy = false
      enrollmentMessage = "recording cancelled."
    }

    func finishEnrollment() {
      guard enrollmentRecording else { return }
      enrollmentTask?.cancel()
      enrollmentTask = nil
      let capture = mic.finish()
      mic.close()
      enrollmentRecording = false
      enrolling = false
      guard let capture else {
        busy = false
        enrollmentMessage = "recording unavailable. try again."
        return
      }
      enrollmentMessage = "checking your voice."
      Task {
        defer {
          capture.discard()
          busy = false
        }
        do {
          try await SpeakerFilter.shared.enroll(capture.url)
          UserDefaults.standard.set(true, forKey: "speakerFilterEnabled")
          enrollmentMessage = "voice saved."
        } catch {
          enrollmentMessage = error.localizedDescription
        }
      }
    }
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
          self?.cancelEnrollment()
          if let mode = self?.active { self?.stats.fail(mode, .recording) }
          // cancel() leaves ongoing transcription alone, but its warm mic must still stop.
          if let self, self.busy, self.armedUntil != nil {
            self.mic.close()
            self.armedUntil = nil
          }
          self?.cancel()
          self?.status = "audio interrupted."
        }
      }
      NotificationCenter.default.addObserver(
        forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.cancelEnrollment() }
      }
      pathMonitor.pathUpdateHandler = { [weak self] _ in
        Task { @MainActor [weak self] in
          guard let self, UIApplication.shared.applicationState == .active else { return }
          self.pathRefreshTask?.cancel()
          self.pathRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await self?.refreshMacConnection()
          }
        }
      }
      pathMonitor.start(queue: pathQueue)
      syncKeyboardSnapshot()
      importKeyboardHistory()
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
    #if os(iOS)
      syncKeyboardSnapshot()
    #endif
  }
  #if os(iOS)
    private func syncKeyboardSnapshot() {
      guard loaded else { return }
      Bridge.saveKeyboardSnapshot(
        KeyboardSnapshot(
          terms: db.terms, useDictation: useDictation,
          language: language.rawValue, previousLanguage: previousLanguage.rawValue))
    }

    private func importKeyboardHistory() {
      guard loaded else { return }
      let pending = Bridge.drainKeyboardHistory()
      guard !pending.isEmpty else { return }
      let existing = Set(db.history.map(\.id))
      let fresh = pending.filter { !existing.contains($0.id) }
      guard !fresh.isEmpty else { return }
      db.history.insert(contentsOf: fresh, at: 0)
      save()
    }
  #endif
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
    let vocabulary = DeveloperVocabulary.hints(
      library.vocabulary(for: script.style), style: script.style, coding: false)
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
        for (index, spoken) in SpeechLanguage.spoken.enumerated() {
          try Task.checkCancellation()
          status = "preparing offline speech (\(index + 1) of \(SpeechLanguage.spoken.count)): \(spoken.label)"
          try await SpeechEngine.install(dictation: useDictation, language: spoken)
        }
        try Task.checkCancellation()
        status = "checking built-in language detection…"
        try await LanguageDetector.shared.prepare()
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
        finishCurrentRecording()
        return
      }
    }
    #if os(iOS)
      if enrollmentRecording && !mic.running {
        cancelEnrollment()
        enrollmentMessage = "microphone disconnected."
      }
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
      if let activity = keyboardActivity {
        // The original keyboard consumes its offer on attachment. A lost field
        // must not leave an unattended microphone recording in the background.
        if activity.activityState != .active ||
          (Date().timeIntervalSince(started) > 4 && Bridge.peek("shortcut")?.id == keyboardID)
        {
          cancel()
          status = "keyboard unavailable. tap the text field and try again."
          return
        }
      } else if let expiry = armedUntil {
        guard mic.running else {
          cancel()
          status = "microphone disconnected."
          return
        }
        if active == nil && !busy && (expiry < Date() || needsPreparation) {
          cancel()
          return
        }
      } else {
        return
      }
      publishKeyboardState()
      guard !busy, let packet = Bridge.take("cmd"), abs(packet.date.timeIntervalSinceNow) < 3
      else { return }
      if active == .keyboard, packet.id == keyboardID {
        if packet.value == "cancel" {
          if armMinutes == 0 { cancel() } else { discardDictation() }
        } else if packet.value == "stop" {
          finishCurrentRecording()
        }
      } else if active == nil, armedUntil != nil {
        if packet.value == "mic:0" {
          cancel()
        } else if packet.value.hasPrefix("mic:"),
          let minutes = Int(packet.value.dropFirst(4)),
          [Self.alwaysReadyMinutes, 5, 15, 60].contains(minutes)
        {
          armMinutes = minutes
        } else if packet.value == "start" {
          Task {
            guard !busy, active == nil, armedUntil != nil else { return }
            keyboardID = packet.id
            if language.allowsEnglishStyle, let style = Style(rawValue: packet.style) { db.style = style }
            await toggle(.keyboard)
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
    armedUntil = armDeadline
    status = armMinutes == 0 ? "keyboard ready for one recording." : "keyboard ready."
  }
  // `quietly` discards an accidental tap without a message.
  func cancel(quietly: Bool = false) {
    #if os(iOS)
      if checkingMac {
        macCheck?.cancel()
        macCheck = nil
        checkingMac = false
        status = quietly ? "ready." : "stopped."
        return
      }
    #endif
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
      endKeyboardActivity()
      macCleanup = nil
      Bridge.defaults.removeObject(forKey: "beat")
    #endif
  }

  private func recognitionHints(for mode: Mode) -> [String] {
    #if os(macOS)
      let coding = mode == .cursor && target?.isCoding == true
    #else
      let coding = false
    #endif
    return DeveloperVocabulary.hints(
      db.vocabulary(for: currentStyle), style: currentStyle, coding: coding)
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
        guard mode != .comparison else { return nil }
        var warm: (@Sendable () -> Void)?
        #if !APP_STORE || !os(iOS)
          if language == .automatic {
            warm = { [weak self] in
              Task { @MainActor in
                guard let self, self.requestID == session, self.active != nil || self.busy else { return }
                self.warmCleanup()
              }
            }
          }
        #endif
        return LiveSpeech(
          dictation: useDictation, vocabulary: recognitionHints(for: mode),
          language: language, previous: previousLanguage, onEnglishDetected: warm)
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
          checkingMac = true
          let check = Task {
            try await Client.shared.send(Wire(action: .begin, id: requestID), host: host, timeout: 6)
          }
          macCheck = check
          defer {
            if macCheck == check { macCheck = nil }
            checkingMac = false
          }
          let reply: Reply
          do {
            reply = try await check.value
          } catch is CancellationError {
            throw CancellationError()
          } catch {
            macConnection = .disconnected(error.localizedDescription)
            throw error
          }
          macConnection = .connected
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
        filterCurrentTake = UserDefaults.standard.bool(forKey: "speakerFilterEnabled")
        try mic.start(live: filterCurrentTake ? nil : recognizer())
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
    } catch is CancellationError {
      guard session == requestID else { return }
      active = nil
      busy = false
      mic.close()
      armedUntil = nil
      status = "stopped."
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
  private func finishCurrentRecording() {
    let id = requestID
    Task {
      guard requestID == id else { return }
      await finish()
    }
  }

  private func finish() async {
    guard !busy, let mode = active else { return }
    active = nil
    capturing = false
    busy = true
    status = "transcribing…"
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
    if armedUntil != nil && armMinutes != 0 {
      if !alwaysReady { armedUntil = armDeadline }
    } else {
      mic.close()
      #if os(iOS)
        if armedUntil != nil {
          armedUntil = nil
          if !deliveringToKeyboard { Bridge.defaults.removeObject(forKey: "beat") }
        }
      #endif
    }
    #if os(iOS)
      endKeyboardActivity()
    #endif
    guard let capture else {
      stats.fail(mode, .recording)
      status = "recording unavailable."
      #if os(iOS)
        reportKeyboardFailure()
      #endif
      return
    }
    let duration = capture.seconds
    #if os(iOS)
      let recording: URL
      if filterCurrentTake {
        let comparison = comparisonID
        status = "checking your voice."
        do {
          defer { capture.discard() }
          recording = try await SpeakerFilter.shared.filter(capture.url)
        } catch {
          guard mode != .comparison || comparisonID == comparison else { return }
          stats.fail(mode, .recognition)
          status = error.localizedDescription
          reportKeyboardFailure()
          return
        }
        guard mode != .comparison || comparisonID == comparison else {
          try? FileManager.default.removeItem(at: recording)
          return
        }
        status = "transcribing…"
      } else {
        recording = capture.url
      }
      defer {
        if filterCurrentTake {
          try? FileManager.default.removeItem(at: recording)
        } else {
          capture.discard()
        }
      }
    #else
      let recording = capture.url
      defer { capture.discard() }
    #endif
    if mode == .comparison {
      await compare(recording)
      return
    }
    #if !APP_STORE || !os(iOS)
      if language == .english { warmCleanup() }
    #endif
    var stage = SessionMetrics.Failure.recognition
    do {
      let spoken: SpeechLanguage
      let heard: String?
      if let live = capture.live {
        (spoken, heard) = try await live.result()
      } else {
        #if os(iOS)
          guard filterCurrentTake else { throw Problem("speech recognizer unavailable.") }
          spoken = try await filteredLanguage(recording)
          heard = nil
        #else
          throw Problem("speech recognizer unavailable.")
        #endif
      }
      if spoken != .english { currentStyle = .verbatim }
      let raw: String
      if let heard {
        raw = heard
      } else {
        raw = try await SpeechEngine.recognize(
          recording, dictation: useDictation, vocabulary: recognitionHints(for: mode),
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
              copyToClipboard(text)
              return
            }
          } else {
            copyToClipboard(text)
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
      #if os(iOS)
        reportKeyboardFailure()
      #endif
    }
  }
  #if os(iOS)
    private func reportKeyboardFailure() {
      guard deliveringToKeyboard else { return }
      Bridge.send(Packet(id: keyboardID, value: "", style: "error"), "result")
      resultExpiry = Date().addingTimeInterval(30)
    }

    private func filteredLanguage(_ recording: URL) async throws -> SpeechLanguage {
      guard language == .automatic else { return language }
      // SpeakerFilter writes mono 16 kHz PCM. Only read the detector's first four seconds.
      let file = try AVAudioFile(forReading: recording)
      guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 64_000)
      else { throw SpeechEngine.EmptyInput.audio }
      try file.read(into: buffer)
      guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else {
        throw SpeechEngine.EmptyInput.audio
      }
      let samples = Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
      let code = try await LanguageDetector.shared.identify(samples)
      return SpeechLanguage.automatic.resolved(code: code, previous: previousLanguage)
    }

    // Called only by the system's recording intent. A keyboard extension cannot
    // grant itself microphone access or launch a background recording.
    func toggleKeyboardShortcut() async throws {
      if keyboardActivity != nil, active == .keyboard {
        await finish()
        return
      }
      guard loaded, !busy, active == nil, comparisonID == nil else {
        throw Problem("finish the current task first.")
      }
      guard !needsPreparation, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
        throw Problem("prepare offline speech in microphonia first.")
      }
      guard let focus = Bridge.peek("focus"), focus.value == "visible",
        abs(focus.date.timeIntervalSinceNow) < 3
      else { throw Problem("select the microphonia keyboard with full access in a text field.") }
      guard ActivityAuthorizationInfo().areActivitiesEnabled else {
        throw Problem("allow live activities for microphonia in settings.")
      }
      let activity = try Activity.request(
        attributes: RecordingAttributes(started: Date()),
        content: ActivityContent(state: RecordingAttributes.ContentState(), staleDate: nil))
      // A shortcut always records a single take, even if a timed session was open.
      armedUntil = nil
      keyboardActivity = activity
      keyboardID = UUID().uuidString
      if language.allowsEnglishStyle, let style = Style(rawValue: focus.style) { db.style = style }
      await toggle(.keyboard)
      guard active == .keyboard, capturing else {
        endKeyboardActivity()
        throw Problem(status)
      }
      publishKeyboardState()
      Bridge.send(Packet(id: keyboardID, value: focus.id), "shortcut")
    }

    private func endKeyboardActivity() {
      guard let activity = keyboardActivity else { return }
      keyboardActivity = nil
      Bridge.take("shortcut", matching: keyboardID)
      Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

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
      if needsPreparation || AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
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
      if !alwaysReady { armedUntil = armDeadline }
      status = "cancelled."
    }
    private func endBackground() {
      if background != .invalid {
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
      }
    }
    func noteMacReachable(_ reachable: Bool, reason: String? = nil) {
      guard TailnetEndpoint.url(db.host) != nil, Key.read() != nil else {
        macConnection = .unpaired
        return
      }
      macConnection = reachable ? .connected : .disconnected(reason ?? "mac not connected.")
    }

    func refreshMacConnection(reportError: Bool = false) async {
      let host = db.host
      guard TailnetEndpoint.url(host) != nil, Key.read() != nil else {
        macConnection = .unpaired
        return
      }
      guard active == nil, !busy, comparisonID == nil else { return }
      if reportError || macConnection == .unpaired {
        macConnection = .checking
      }
      do {
        let reply = try await Client.shared.send(Wire(action: .ping), host: host, timeout: 3)
        guard host == db.host else { return }
        if reply.ok {
          macConnection = .connected
          if reportError { status = "mac connected." }
        } else {
          macConnection = .disconnected(reply.message)
          if reportError { status = reply.message }
        }
      } catch is CancellationError {
        if macConnection == .checking { macConnection = .disconnected("cancelled.") }
      } catch {
        guard host == db.host else { return }
        let message = error.localizedDescription
        macConnection = .disconnected(message)
        if reportError { status = message }
      }
    }

    @discardableResult
    func deliver(_ entry: Entry, to destination: String, retry: Bool) async throws -> TimeInterval {
      do {
        if retry {
          let r = try await Client.shared.send(Wire(action: .begin, id: entry.id), host: destination)
          macConnection = .connected
          guard r.ok else { throw Problem(r.message) }
        }
        let reply = try await Client.shared.send(
          Wire(action: .insert, id: entry.id, text: entry.text), host: destination)
        macConnection = .connected
        guard reply.ok else { throw Problem(reply.message) }
        let acknowledged = ProcessInfo.processInfo.systemUptime
        if let i = db.history.firstIndex(where: { $0.id == entry.id }) {
          db.history[i].pending = false
        }
        status = reply.message
        save()
        return acknowledged
      } catch {
        if !(error is CancellationError) {
          // Keep .connected if the Mac itself answered with a cursor/target error.
          if macConnection != .connected || !error.localizedDescription.contains("target") {
            noteMacReachable(false, reason: error.localizedDescription)
          }
        }
        throw error
      }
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
      let reply: Reply
      do {
        reply = try await Client.shared.send(
          Wire(action: .sync, notes: db.notes, baseline: base), host: db.host, timeout: 15)
        macConnection = .connected
      } catch {
        if !(error is CancellationError) {
          noteMacReachable(false, reason: error.localizedDescription)
        }
        throw error
      }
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
