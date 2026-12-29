import Accelerate
import CoreML
import Foundation

nonisolated enum SpeakerEmbedding {
    private enum Failure: LocalizedError {
        case audio, model

        var errorDescription: String? {
            switch self {
            case .audio: "couldn’t identify a voice in this recording."
            case .model: "couldn’t run the voice filter."
            }
        }
    }

    // The compiled CamPlusPlus_fixed model has a fixed Float16 input despite
    // the upstream README describing a variable-length model.
    private static let frames = 500
    private static let bands = 80
    private static let length = 400
    private static let hop = 160
    private static let fftSize = 512
    private static let window: [Float] = (0..<length).map { index in
        let phase = 2 * Double.pi * Double(index) / Double(length - 1)
        return Float(pow(0.5 - 0.5 * cos(phase), 0.85))
    }

    // Each FFT bin contributes to at most two adjacent triangles.
    private struct Bin {
        let index: Int
        let left: Int
        let fraction: Float
    }

    private static let bins: [Bin] = {
        func mel(_ hz: Double) -> Double { 1127 * log1p(hz / 700) }
        let low = mel(20)
        let step = (mel(8000) - low) / Double(bands + 1)
        return (1..<(fftSize / 2)).map { index in
            let position = (mel(Double(index) * 16000 / Double(fftSize)) - low) / step
            return Bin(index: index, left: Int(position) - 1, fraction: Float(position - floor(position)))
        }
    }()

    // MLModel requires serialized access even if callers use different actors.
    private final class Predictor: @unchecked Sendable {
        private let lock = NSLock()
        private var model: MLModel?

        func predict(_ input: MLMultiArray) throws -> [Float] {
            lock.lock()
            defer { lock.unlock() }
            if model == nil {
                guard let url = Bundle.main.url(forResource: "CamPlusPlus", withExtension: "mlmodelc") else {
                    throw Failure.model
                }
                let configuration = MLModelConfiguration()
                configuration.computeUnits = .cpuOnly
                model = try MLModel(contentsOf: url, configuration: configuration)
            }
            let features = try MLDictionaryFeatureProvider(dictionary: ["mel_features": input])
            guard let result = try model?.prediction(from: features),
                  let embedding = result.featureValue(for: "embedding")?.multiArrayValue,
                  embedding.shape == [1, 192] else { throw Failure.model }
            var vector = (0..<192).map { embedding[$0].floatValue }
            let norm = sqrt(vDSP.sumOfSquares(vector))
            guard norm.isFinite, norm > 0 else { throw Failure.audio }
            for i in vector.indices { vector[i] /= norm }
            return vector
        }
    }

    private static let predictor = Predictor()

    /// Input is mono, 16 kHz, normalized PCM. Ignore incomplete edge frames.
    static func extract(_ samples: ArraySlice<Float>) throws -> [Float] {
        guard samples.count >= length + 9 * hop else { throw Failure.audio }
        let count = min(frames, 1 + (samples.count - length) / hop)
        let start = samples.startIndex + (samples.count - length - (count - 1) * hop) / 2
        let features = try filterbank(samples, start: start, count: count)
        let input = try MLMultiArray(shape: [1, NSNumber(value: frames), NSNumber(value: bands)], dataType: .float16)
        input.withUnsafeMutableBufferPointer(ofType: Float16.self) { buffer, strides in
            // Repeat speech rather than adding silence to short windows.
            for t in 0..<frames {
                let source = (t % count) * bands
                for band in 0..<bands {
                    buffer[t * strides[1] + band * strides[2]] = Float16(features[source + band])
                }
            }
        }
        return try predictor.predict(input)
    }

    private static func filterbank(_ samples: ArraySlice<Float>, start: Int, count: Int) throws -> [Float] {
        let logSize = vDSP_Length(fftSize.trailingZeroBitCount)
        guard let setup = vDSP_create_fftsetup(logSize, FFTRadix(kFFTRadix2)) else { throw Failure.model }
        defer { vDSP_destroy_fftsetup(setup) }
        var real = [Float](repeating: 0, count: fftSize)
        var imaginary = [Float](repeating: 0, count: fftSize)
        var features = [Float](repeating: 0, count: count * bands)
        var means = [Float](repeating: 0, count: bands)
        for t in 0..<count {
            let offset = start + t * hop
            let frame = samples[offset..<(offset + length)]
            let dc = vDSP.mean(frame)
            var previous = frame[offset] - dc
            for i in 0..<length {
                let value = frame[offset + i] - dc
                real[i] = (value - 0.97 * previous) * window[i]
                previous = value
            }
            for i in length..<fftSize { real[i] = 0 }
            vDSP.clear(&imaginary)
            try real.withUnsafeMutableBufferPointer { r in
                try imaginary.withUnsafeMutableBufferPointer { i in
                    guard let rp = r.baseAddress, let ip = i.baseAddress else { throw Failure.model }
                    var split = DSPSplitComplex(realp: rp, imagp: ip)
                    vDSP_fft_zip(setup, &split, 1, logSize, FFTDirection(FFT_FORWARD))
                }
            }
            let row = t * bands
            for bin in bins {
                let re = real[bin.index], im = imaginary[bin.index]
                let power = re * re + im * im
                if bin.left >= 0 { features[row + bin.left] += power * (1 - bin.fraction) }
                if bin.left + 1 < bands { features[row + bin.left + 1] += power * bin.fraction }
            }
            for band in 0..<bands {
                let value = log(max(features[row + band], Float.ulpOfOne))
                guard value.isFinite else { throw Failure.audio }
                features[row + band] = value
                means[band] += value
            }
        }
        for band in 0..<bands { means[band] /= Float(count) }
        var varied = false
        for i in features.indices {
            features[i] -= means[i % bands]
            if abs(features[i]) > 0.001 { varied = true }
        }
        guard varied else { throw Failure.audio }
        return features
    }
}
