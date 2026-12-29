import AVFoundation
import Accelerate
import Foundation

actor SpeakerFilter {
  static let shared = SpeakerFilter()
  private let second = 16_000
  // Short, repeated windows can score highly even for unrelated voices.
  // Favor rejecting an uncertain turn over inserting someone else's words.
  private let threshold: Float = 0.79

  private nonisolated static var profile: URL {
    URL.applicationSupportDirectory.appending(path: "Speaker/voice.json")
  }

  nonisolated static var enrolled: Bool {
    FileManager.default.fileExists(atPath: profile.path)
  }

  func remove() throws {
    if Self.enrolled { try FileManager.default.removeItem(at: Self.profile) }
  }

  func enroll(_ url: URL) throws {
    var audio = [Float]()
    try stream(url) { chunk in
      guard audio.count + chunk.count <= 15 * second else { throw VoiceError.duration }
      audio.append(contentsOf: chunk)
    }
    guard audio.count >= 6 * second else { throw VoiceError.duration }

    // Independent excerpts: overlapping audio would artificially raise agreement.
    var voices = [[Float]]()
    for i in 0..<3 {
      let part = audio[(i * audio.count / 3)..<((i + 1) * audio.count / 3)]
      guard activeSamples(part) >= part.count / 3 else { throw VoiceError.quiet }
      let voice = try SpeakerEmbedding.extract(part)
      guard voices.allSatisfy({ vDSP.dot($0, voice) >= 0.60 }) else { throw VoiceError.inconsistent }
      voices.append(voice)
    }
    var sum = voices[0]
    for voice in voices.dropFirst() {
      for i in sum.indices { sum[i] += voice[i] }
    }
    let norm = sqrt(vDSP.dot(sum, sum))
    guard norm.isFinite, norm > 0 else { throw VoiceError.inconsistent }
    let data = try JSONEncoder().encode(sum.map { $0 / norm })
    try Task.checkCancellation()
    var folder = Self.profile.deletingLastPathComponent()
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try folder.setResourceValues(values)
    #if os(iOS)
      try data.write(to: Self.profile, options: [.atomic, .completeFileProtection])
    #else
      try data.write(to: Self.profile, options: .atomic)
    #endif
  }

  func filter(_ url: URL) throws -> URL {
    guard Self.enrolled else { throw VoiceError.profile }
    let voice = try JSONDecoder().decode([Float].self, from: Data(contentsOf: Self.profile))
    guard voice.count == 192, abs(vDSP.dot(voice, voice) - 1) < 0.001 else {
      throw VoiceError.profile
    }
    let result = URL.temporaryDirectory.appending(path: UUID().uuidString + ".caf")
    do {
      try select(url, voice: voice, destination: result)
      return result
    } catch {
      try? FileManager.default.removeItem(at: result)
      throw error
    }
  }

  private func select(_ url: URL, voice: [Float], destination: URL) throws {
    guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(2 * second)),
      let channel = buffer.floatChannelData?[0]
    else { throw VoiceError.audio }
    let output = try AVAudioFile(forWriting: destination, settings: format.settings)
    defer { output.close() }
    var written = 0
    var window = [Float]()
    window.reserveCapacity(2 * second)
    var previous: Bool?

    func matches() throws -> Bool {
      guard activeSamples(window[...]) >= second / 3 else { return false }
      return try vDSP.dot(voice, SpeakerEmbedding.extract(window[...])) >= threshold
    }

    func emit(_ samples: ArraySlice<Float>) throws {
      samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: $0.count) }
      buffer.frameLength = AVAudioFrameCount(samples.count)
      try output.write(from: buffer)
      written += samples.count
    }

    // A shared second must pass both windows. Never append an unverified tail.
    try stream(url) { chunk in
      var rest = chunk[...]
      while !rest.isEmpty {
        let n = min(2 * second - window.count, rest.count)
        window.append(contentsOf: rest.prefix(n))
        rest = rest.dropFirst(n)
        if window.count == 2 * second {
          let match = try matches()
          if match && previous != false { try emit(window.prefix(second)) }
          previous = match
          window.removeFirst(second)
        }
      }
    }
    guard window.count >= second else { throw VoiceError.short }
    if window.count == second, let previous {
      if previous { try emit(window[...]) }
    } else if try matches() {
      try emit(window.dropFirst(previous == false ? second : 0))
    }
    try Task.checkCancellation()
    guard written >= second else { throw VoiceError.noMatch }
  }

  // Count 20 ms frames above -50 dBFS rather than letting a peak open the gate.
  private func activeSamples(_ samples: ArraySlice<Float>) -> Int {
    var count = 0
    for start in stride(from: samples.startIndex, to: samples.endIndex, by: 320) {
      let frame = samples[start..<min(start + 320, samples.endIndex)]
      if vDSP.rootMeanSquare(frame) >= 0.00316 { count += frame.count }
    }
    return count
  }

  private func stream(_ url: URL, consume: (UnsafeBufferPointer<Float>) throws -> Void) throws {
    let source = try VoiceSource(url)
    guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
      let converter = AVAudioConverter(from: source.file.processingFormat, to: format),
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096),
      let channel = buffer.floatChannelData?[0]
    else { throw VoiceError.audio }
    converter.downmix = true
    while true {
      try Task.checkCancellation()
      var error: NSError?
      buffer.frameLength = 0
      let status = converter.convert(to: buffer, error: &error) { packets, state in
        source.read(packets, state)
      }
      if let failure = source.failure { throw failure }
      if let error { throw error }
      guard status == .haveData || status == .endOfStream else { throw VoiceError.audio }
      if buffer.frameLength > 0 {
        try consume(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
      }
      if status == .endOfStream { return }
      guard buffer.frameLength > 0 else { throw VoiceError.audio }
    }
  }
}

// Confined to a single synchronous conversion and its serial input callbacks.
private nonisolated final class VoiceSource: @unchecked Sendable {
  let file: AVAudioFile
  private let buffer: AVAudioPCMBuffer
  private(set) var failure: Error?

  init(_ url: URL) throws {
    file = try AVAudioFile(forReading: url)
    guard let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384)
    else { throw VoiceError.audio }
    buffer = input
  }

  func read(_ packets: AVAudioPacketCount, _ state: UnsafeMutablePointer<AVAudioConverterInputStatus>)
    -> AVAudioBuffer?
  {
    do {
      let remaining = file.length - file.framePosition
      guard remaining > 0 else {
        state.pointee = .endOfStream
        return nil
      }
      try file.read(into: buffer, frameCount: min(packets, buffer.frameCapacity, AVAudioFrameCount(clamping: remaining)))
      if buffer.frameLength > 0 {
        state.pointee = .haveData
        return buffer
      }
    } catch {
      failure = error
    }
    state.pointee = .endOfStream
    return nil
  }
}

private nonisolated enum VoiceError: LocalizedError {
  case duration, quiet, inconsistent, profile, audio, short, noMatch
  var errorDescription: String? {
    switch self {
    case .duration: "record between 6 and 15 seconds of speech."
    case .quiet: "speak clearly throughout the recording and move closer to the microphone."
    case .inconsistent: "your voice changed during setup. try again with only you speaking."
    case .profile: "set up your voice again before recording."
    case .audio: "could not read audio for voice matching."
    case .short: "speak for at least a second to match your voice."
    case .noMatch: "could not match your voice. try speaking closer to the microphone."
    }
  }
}
