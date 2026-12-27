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
    let loaded = try MLModel(contentsOf: LanguageAssets.modelURL, configuration: configuration)
    model = loaded
    return loaded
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

    // Indices in VoxLingua107.labels.json. Compare only supported languages: short
    // words may spread probability across many of the other 104 labels.
    let english = exp(scores[20].doubleValue)
    let spanish = exp(scores[22].doubleValue)
    let arabic = exp(scores[3].doubleValue)
    let best = max(english, spanish, arabic)
    guard best > 0.55 * (english + spanish + arabic) else { return nil }
    if best == english { return "en" }
    return best == spanish ? "es" : "ar"
  }

  private enum Failure: LocalizedError {
    case invalidOutput
    var errorDescription: String? { "the language detector returned an invalid result." }
  }
}
