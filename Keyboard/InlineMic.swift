import AVFoundation
import Accelerate
import Foundation
import Speech
import UIKit
import WebKit

/// Captures microphone audio inline inside the keyboard extension via an isolated
/// WebKit media process (`WKWebView` + `getUserMedia`) and streams PCM directly
/// into Apple's out-of-process `SpeechAnalyzer`, avoiding any app switch.
@MainActor final class InlineMic: NSObject, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {
  enum Failure: Error {
    case permissionDenied
    case unavailable(String)
    case noSpeech
  }

  private struct OwnedBuffer: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
  }

  private var webView: WKWebView?
  private var pageLoaded = false
  private var loadContinuations: [CheckedContinuation<Void, Error>] = []
  private var startContinuation: CheckedContinuation<Void, Error>?
  private var stopContinuation: CheckedContinuation<Void, Never>?

  private var audioContinuation: AsyncStream<OwnedBuffer>.Continuation?
  private var transcriptionTask: Task<String, Error>?
  private var isCapturing = false
  private var capturedFrames = 0
  private var onLevel: ((Float) -> Void)?
  private weak var hostView: UIView?

  private func recordDiag(_ note: String) {
    Bridge.defaults.set("\(Int(Date().timeIntervalSince1970)): \(note)", forKey: "inlineMicDiag")
  }

  private static let secureOrigin = URL(string: "https://microphonia.local/")!

  // Keep the HTML self-contained so no network or blob URLs are needed.
  private static let recorderHTML = """
  <!doctype html>
  <html><head><meta charset="utf-8"></head><body><script>
  (function() {
    let stream = null;
    let ctx = null;
    let source = null;
    let processor = null;
    let sink = null;
    let active = false;

    function post(payload) {
      try { window.webkit.messageHandlers.mic.postMessage(payload); } catch (_) {}
    }

    function floatToBase64Int16(input) {
      const len = input.length;
      const bytes = new Uint8Array(len * 2);
      const view = new DataView(bytes.buffer);
      let sum = 0;
      for (let i = 0; i < len; i++) {
        let s = input[i];
        if (s > 1) s = 1;
        else if (s < -1) s = -1;
        sum += s * s;
        view.setInt16(i * 2, s < 0 ? s * 0x8000 : s * 0x7fff, true);
      }
      let bin = "";
      const step = 0x2000;
      for (let i = 0; i < bytes.length; i += step) {
        bin += String.fromCharCode.apply(null, bytes.subarray(i, i + step));
      }
      const rms = Math.sqrt(sum / Math.max(1, len));
      const level = Math.min(1, Math.pow(rms * 5.2, 0.72));
      return { pcm: btoa(bin), level };
    }

    function cleanup() {
      active = false;
      try { if (processor) { processor.onaudioprocess = null; processor.disconnect(); } } catch (_) {}
      try { if (source) source.disconnect(); } catch (_) {}
      try { if (sink) sink.disconnect(); } catch (_) {}
      try { if (stream) stream.getTracks().forEach(t => t.stop()); } catch (_) {}
      try { if (ctx && ctx.state !== "closed") ctx.close(); } catch (_) {}
      processor = null;
      source = null;
      sink = null;
      stream = null;
      ctx = null;
    }

    window.microphoniaStart = async function() {
      cleanup();
      if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
        post({ type: "error", code: "unsupported", message: "inline mic unavailable." });
        return;
      }
      try {
        stream = await navigator.mediaDevices.getUserMedia({
          audio: {
            channelCount: 1,
            echoCancellation: true,
            noiseSuppression: true,
            autoGainControl: true
          }
        });
        const AudioCtx = window.AudioContext || window.webkitAudioContext;
        try {
          ctx = new AudioCtx({ sampleRate: 16000 });
        } catch (_) {
          ctx = new AudioCtx();
        }
        if (ctx.state === "suspended") await ctx.resume();
        source = ctx.createMediaStreamSource(stream);
        processor = ctx.createScriptProcessor(2048, 1, 1);
        sink = ctx.createGain();
        sink.gain.value = 0;
        const rate = ctx.sampleRate || 16000;
        active = true;
        processor.onaudioprocess = function(ev) {
          if (!active) return;
          const ch = ev.inputBuffer.getChannelData(0);
          if (!ch || ch.length === 0) return;
          const encoded = floatToBase64Int16(ch);
          post({ type: "chunk", rate: rate, level: encoded.level, pcm: encoded.pcm });
        };
        source.connect(processor);
        processor.connect(sink);
        sink.connect(ctx.destination);
        post({ type: "started", rate: rate });
      } catch (err) {
        cleanup();
        const name = (err && err.name) ? String(err.name) : "";
        const msg = (err && err.message) ? String(err.message) : "microphone error.";
        const denied = name === "NotAllowedError" || name === "PermissionDeniedError";
        post({ type: "error", code: denied ? "denied" : "failed", message: msg });
      }
    };

    window.microphoniaStop = function() {
      cleanup();
      post({ type: "stopped" });
    };
  })();
  </script></body></html>
  """

  func attach(to parent: UIView) {
    hostView = parent
  }

  /// Warms up the hidden 1x1 WebView so the first dictation tap starts immediately.
  func prewarmIfNeeded() {
    guard webView == nil, let hostView else { return }
    _ = ensureWebView(in: hostView)
  }

  func start(
    language: SpeechLanguage, useDictation: Bool, vocabulary: [String],
    onLevel: @escaping (Float) -> Void
  ) async throws {
    cancel()
    guard let hostView else { throw Failure.unavailable("keyboard view unavailable.") }
    self.onLevel = onLevel
    capturedFrames = 0

    let view = ensureWebView(in: hostView)
    try await waitUntilLoaded(view)

    let effectiveLanguage: SpeechLanguage = language == .automatic ? .english : language
    let (stream, continuation) = AsyncStream.makeStream(of: OwnedBuffer.self)
    audioContinuation = continuation
    transcriptionTask = Task.detached(priority: .userInitiated) {
      try await Self.transcribeStream(
        stream, language: effectiveLanguage, useDictation: useDictation,
        vocabulary: effectiveLanguage == .english ? vocabulary : [])
    }

    do {
      try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
        self.startContinuation = cont
        // Append `void 0;` so evaluateJavaScript does not return a JS Promise
        // (WKWebView rejects Promise return values with WKErrorCode 5).
        view.evaluateJavaScript("window.microphoniaStart(); void 0;") { _, error in
          if let error {
            Task { @MainActor [weak self] in
              self?.recordDiag("eval-start-error: \(error.localizedDescription)")
              self?.resolveStart(.failure(Failure.unavailable(error.localizedDescription)))
            }
          }
        }
        // Never hang indefinitely if WebKit stalls under Lockdown Mode.
        Task { @MainActor [weak self] in
          try? await Task.sleep(for: .seconds(5))
          guard self?.startContinuation != nil else { return }
          self?.recordDiag("start-timeout")
          self?.resolveStart(.failure(Failure.unavailable("inline mic timed out.")))
        }
      }
      isCapturing = true
      recordDiag("capturing")
    } catch {
      recordDiag("start-caught: \(error)")
      cancel()
      throw error
    }
  }

  func stop() async throws -> String {
    guard isCapturing || transcriptionTask != nil else { throw Failure.noSpeech }
    isCapturing = false
    onLevel?(0)

    if let webView {
      await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
        self.stopContinuation = cont
        webView.evaluateJavaScript("if (window.microphoniaStop) { window.microphoniaStop(); } void 0;") { _, _ in }
        Task { @MainActor [weak self] in
          try? await Task.sleep(for: .milliseconds(350))
          self?.resolveStop()
        }
      }
    }

    audioContinuation?.finish()
    audioContinuation = nil

    guard let task = transcriptionTask else { throw Failure.noSpeech }
    transcriptionTask = nil
    do {
      let raw = try await task.value
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      recordDiag("stop-ok frames=\(capturedFrames) chars=\(trimmed.count)")
      guard !trimmed.isEmpty else { throw Failure.noSpeech }
      return trimmed
    } catch {
      recordDiag("stop-error frames=\(capturedFrames) err=\(error)")
      throw error
    }
  }

  func cancel() {
    isCapturing = false
    onLevel?(0)
    onLevel = nil
    resolveStart(.failure(CancellationError()))
    resolveStop()
    audioContinuation?.finish()
    audioContinuation = nil
    transcriptionTask?.cancel()
    transcriptionTask = nil
    webView?.evaluateJavaScript(
      "if (window.microphoniaStop) { window.microphoniaStop(); } void 0;", completionHandler: nil)
  }

  func teardown() {
    cancel()
    for cont in loadContinuations { cont.resume(throwing: CancellationError()) }
    loadContinuations.removeAll()
    if let webView {
      webView.configuration.userContentController.removeScriptMessageHandler(forName: "mic")
      webView.navigationDelegate = nil
      webView.uiDelegate = nil
      webView.removeFromSuperview()
    }
    webView = nil
    pageLoaded = false
  }

  // MARK: - WebView Setup

  private func ensureWebView(in parent: UIView) -> WKWebView {
    if let webView {
      if webView.superview !== parent { parent.insertSubview(webView, at: 0) }
      return webView
    }
    let config = WKWebViewConfiguration()
    config.allowsInlineMediaPlayback = true
    config.mediaTypesRequiringUserActionForPlayback = []
    config.websiteDataStore = .nonPersistent()
    let controller = WKUserContentController()
    controller.add(WeakScriptHandler(self), name: "mic")
    config.userContentController = controller

    let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: config)
    view.isUserInteractionEnabled = false
    view.alpha = 0.01
    view.isOpaque = false
    view.backgroundColor = .clear
    view.accessibilityElementsHidden = true
    view.uiDelegate = self
    view.navigationDelegate = self
    parent.insertSubview(view, at: 0)
    webView = view
    pageLoaded = false
    view.loadHTMLString(Self.recorderHTML, baseURL: Self.secureOrigin)
    return view
  }

  private func waitUntilLoaded(_ view: WKWebView) async throws {
    if pageLoaded { return }
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
      loadContinuations.append(cont)
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: .seconds(3))
        guard let self, !self.pageLoaded, !self.loadContinuations.isEmpty else { return }
        let pending = self.loadContinuations
        self.loadContinuations.removeAll()
        for c in pending { c.resume(throwing: Failure.unavailable("inline mic did not load.")) }
      }
    }
  }

  private func resolveStart(_ result: Result<Void, Error>) {
    guard let cont = startContinuation else { return }
    startContinuation = nil
    cont.resume(with: result)
  }

  private func resolveStop() {
    guard let cont = stopContinuation else { return }
    stopContinuation = nil
    cont.resume()
  }

  // MARK: - WKNavigationDelegate & WKUIDelegate

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    pageLoaded = true
    let pending = loadContinuations
    loadContinuations.removeAll()
    for cont in pending { cont.resume() }
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    let pending = loadContinuations
    loadContinuations.removeAll()
    for cont in pending { cont.resume(throwing: Failure.unavailable(error.localizedDescription)) }
  }

  func webView(
    _ webView: WKWebView,
    requestMediaCapturePermissionFor origin: WKSecurityOrigin,
    initiatedByFrame frame: WKFrameInfo,
    type: WKMediaCaptureType,
    decisionHandler: @escaping (WKPermissionDecision) -> Void
  ) {
    decisionHandler(type == .microphone ? .grant : .deny)
  }

  // MARK: - WKScriptMessageHandler

  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    guard message.name == "mic", let body = message.body as? [String: Any],
      let type = body["type"] as? String
    else { return }
    switch type {
    case "started":
      let rate = body["rate"] as? Double ?? 0
      recordDiag("js-started rate=\(rate)")
      resolveStart(.success(()))
    case "stopped":
      resolveStop()
    case "error":
      let code = body["code"] as? String ?? "failed"
      let msg = body["message"] as? String ?? "microphone unavailable."
      recordDiag("js-error code=\(code) msg=\(msg)")
      resolveStart(.failure(code == "denied" ? Failure.permissionDenied : Failure.unavailable(msg)))
    case "chunk":
      guard isCapturing, let continuation = audioContinuation,
        let b64 = body["pcm"] as? String,
        let data = Data(base64Encoded: b64),
        let rate = body["rate"] as? Double, rate > 0
      else { return }
      if let level = body["level"] as? Double {
        onLevel?(Float(level))
      }
      if let buffer = Self.makePCMBuffer(fromInt16LE: data, sampleRate: rate) {
        capturedFrames += Int(buffer.frameLength)
        continuation.yield(OwnedBuffer(buffer: buffer))
      }
    default:
      break
    }
  }

  private static func makePCMBuffer(fromInt16LE data: Data, sampleRate: Double) -> AVAudioPCMBuffer? {
    let sampleCount = data.count / 2
    guard sampleCount > 0,
      let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sampleCount)),
      let dst = buffer.floatChannelData?[0]
    else { return nil }
    buffer.frameLength = AVAudioFrameCount(sampleCount)
    data.withUnsafeBytes { raw in
      let samples = raw.bindMemory(to: Int16.self)
      var scale: Float = 1.0 / 32768.0
      vDSP_vflt16(samples.baseAddress!, 1, dst, 1, vDSP_Length(sampleCount))
      vDSP_vsmul(dst, 1, &scale, dst, 1, vDSP_Length(sampleCount))
    }
    return buffer
  }

  // MARK: - On-Device SpeechAnalyzer (Out-of-Process)

  private enum Transcriber: Sendable {
    case speech(SpeechTranscriber)
    case dictation(DictationTranscriber)

    var module: any SpeechModule {
      switch self {
      case .speech(let m): m
      case .dictation(let m): m
      }
    }

    func transcript() async throws -> String {
      var text = ""
      switch self {
      case .speech(let m):
        for try await result in m.results where result.isFinal {
          text += String(result.text.characters)
        }
      case .dictation(let m):
        for try await result in m.results where result.isFinal {
          text += String(result.text.characters)
        }
      }
      return text
    }
  }

  private static func resolveTranscriber(
    language: SpeechLanguage, useDictation: Bool
  ) async throws -> Transcriber {
    let requested = Locale(identifier: language.rawValue)
    func make(dictation: Bool) async -> Transcriber? {
      if dictation {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: requested),
          locale.language.languageCode?.identifier == language.code
        else { return nil }
        return .dictation(DictationTranscriber(locale: locale, preset: .longDictation))
      }
      guard SpeechTranscriber.isAvailable,
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested),
        locale.language.languageCode?.identifier == language.code
      else { return nil }
      return .speech(
        SpeechTranscriber(
          locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: []))
    }

    if let primary = await make(dictation: language == .arabic || useDictation) { return primary }
    if language != .arabic, let alt = await make(dictation: !useDictation) { return alt }
    throw Failure.unavailable("prepare speech in microphonia first.")
  }

  private static func transcribeStream(
    _ stream: AsyncStream<OwnedBuffer>,
    language: SpeechLanguage,
    useDictation: Bool,
    vocabulary: [String]
  ) async throws -> String {
    let transcriber = try await resolveTranscriber(language: language, useDictation: useDictation)
    let analyzer = SpeechAnalyzer(modules: [transcriber.module])
    let consumer = Task { try await transcriber.transcript() }
    defer { consumer.cancel() }
    do {
      if language == .english, !vocabulary.isEmpty {
        let context = AnalysisContext()
        context.contextualStrings = [.general: vocabulary]
        try await analyzer.setContext(context)
      }
      guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: analyzer.modules)
      else { throw Failure.unavailable("speech format unavailable.") }
      try await analyzer.prepareToAnalyze(in: format)
      let resampler = InlineResampler(format)
      let inputs = stream.compactMap { try? resampler.convert($0.buffer) }
      guard let end = try await analyzer.analyzeSequence(inputs) else { throw Failure.noSpeech }
      try Task.checkCancellation()
      try await analyzer.finalizeAndFinish(through: end)
    } catch {
      await analyzer.cancelAndFinishNow()
      throw error
    }
    let text = try await consumer.value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { throw Failure.noSpeech }
    return text
  }
}

/// Breaks the strong retain cycle between WKUserContentController and InlineMic.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
  weak var target: WKScriptMessageHandler?
  init(_ target: WKScriptMessageHandler) { self.target = target }
  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    target?.userContentController(userContentController, didReceive: message)
  }
}

private final class InlineResampler: @unchecked Sendable {
  private let format: AVAudioFormat
  private var converter: AVAudioConverter?
  private var given = false

  init(_ format: AVAudioFormat) { self.format = format }

  func convert(_ source: AVAudioPCMBuffer) throws -> AnalyzerInput {
    guard source.frameLength > 0 else { throw InlineMic.Failure.noSpeech }
    if source.format == format { return AnalyzerInput(buffer: source) }
    if converter?.inputFormat != source.format {
      converter = AVAudioConverter(from: source.format, to: format)
      converter?.primeMethod = .none
    }
    let ratio = format.sampleRate / source.format.sampleRate
    let capacity = AVAudioFrameCount((Double(source.frameLength) * ratio).rounded(.up)) + 32
    guard let converter,
      let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)
    else { throw InlineMic.Failure.unavailable("audio conversion unavailable.") }
    given = false
    var failure: NSError?
    let status = converter.convert(to: output, error: &failure) { _, outStatus in
      if self.given {
        outStatus.pointee = .noDataNow
        return nil
      }
      self.given = true
      outStatus.pointee = .haveData
      return source
    }
    if let failure { throw failure }
    guard status == .haveData || status == .inputRanDry, output.frameLength > 0 else {
      throw InlineMic.Failure.unavailable("audio conversion failed.")
    }
    return AnalyzerInput(buffer: output)
  }
}
