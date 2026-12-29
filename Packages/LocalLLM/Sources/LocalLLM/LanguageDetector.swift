import Accelerate
import CoreML
import Foundation

/// Serializes access to the host app's on-device VoxLingua107 model.
public actor LanguageDetector {
  public static let shared = LanguageDetector()
  private var model: MLModel?
  private init() {}

  private func load() throws -> MLModel {
    if let model { return model }
    let configuration = MLModelConfiguration()
    #if os(macOS)
      // The GPU path can assert in MPS on macOS 26.
      configuration.computeUnits = .cpuAndNeuralEngine
    #else
      // The keyboard's host app also predicts in the background.
      configuration.computeUnits = .cpuOnly
    #endif
    guard let url = Bundle.main.url(forResource: "VoxLingua107", withExtension: "mlmodelc")
    else { throw Failure.missingModel }
    let loaded = try MLModel(contentsOf: url, configuration: configuration)
    model = loaded
    return loaded
  }

  /// Check the bundled model during setup, not after the first recording.
  public func prepare() throws {
    _ = try load()

    // Previous releases compiled the model on device. Remove only this detector's
    // cache and unfinished detector downloads, never the user's cleanup model.
    let fm = FileManager.default
    let folder = URL.applicationSupportDirectory.appending(path: "FlowLocal/Models")
    guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    else { return }
    for item in items {
      if item.lastPathComponent.hasPrefix("voxlingua107-"), item.pathExtension == "mlmodelc" {
        try? fm.removeItem(at: item)
      } else if UUID(uuidString: item.lastPathComponent) != nil,
        (try? fm.contentsOfDirectory(atPath: item.path)) == ["Detector.mlpackage"]
      {
        try? fm.removeItem(at: item)
      }
    }
  }

  /// Takes 16 kHz mono PCM. Silence or an ambiguous recording has no language.
  public func identify(_ samples: [Float]) throws -> String? {
    try Task.checkCancellation()
    let window = 160_000
    let count = min(samples.count, window)
    guard count > 0 else { return nil }
    var peak: Float = 0
    vDSP_maxmgv(samples, 1, &peak, vDSP_Length(count))
    guard peak.isFinite, peak > 0.00003 else { return nil }

    let audio = try MLMultiArray(shape: [1, NSNumber(value: window)], dataType: .float32)
    audio.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in
      let start = buffer.baseAddress!
      // Lift quiet recordings before the model's half-precision feature extraction.
      var gain = min(1, max(0.1, peak)) / peak
      vDSP_vsmul(samples, 1, &gain, start, 1, vDSP_Length(count))
      // Repeat rather than pad: the model expects ten seconds of sound.
      var filled = count
      while filled < window {
        let length = min(filled, window - filled)
        (start + filled).update(from: start, count: length)
        filled += length
      }
    }

    let input = try MLDictionaryFeatureProvider(dictionary: ["samples": audio])
    let prediction = try load().prediction(from: input)
    try Task.checkCancellation()
    guard let scores = prediction.featureValue(for: "logprobs")?.multiArrayValue,
      scores.count == 107, scores.dataType == .float32
    else { throw Failure.invalidOutput }

    // Indices in VoxLingua107.labels.json.
    return Self.supportedCode(
      english: exp(scores[20].doubleValue), spanish: exp(scores[22].doubleValue),
      arabic: exp(scores[3].doubleValue), galician: exp(scores[29].doubleValue))
  }

  static func supportedCode(
    english: Double, spanish: Double, arabic: Double, galician: Double
  ) -> String? {
    let total = english + spanish + arabic
    let best = max(english, spanish, arabic)
    guard best > 0.55 * total else { return nil }
    // VoxLingua often puts Spanish speech under Galician. Only use that
    // evidence if Spanish also clearly beats both other supported languages.
    if best < 0.10 {
      return galician > 0.40 && spanish > 0.95 * total ? "es" : nil
    }
    if best == english { return "en" }
    return best == spanish ? "es" : "ar"
  }

  private enum Failure: LocalizedError {
    case missingModel, invalidOutput
    var errorDescription: String? {
      switch self {
      case .missingModel: "the language detector is missing. reinstall the app or select a language."
      case .invalidOutput: "the language detector returned an invalid result."
      }
    }
  }
}
