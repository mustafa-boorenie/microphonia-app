import CoreML
import CryptoKit
import Foundation

/// Only explicit preparation downloads the detector. Inference uses the compiled model offline.
public enum LanguageAssets {
  private static let revision = "45b2dc580e321f6cf2a4d97f87b3fa6321f23c27"
  private static let source = URL(
    string: "https://huggingface.co/ronyfadel/voxlingua107-coreml/resolve/\(revision)/coreml/"
  )!
  private static let directory = URL.applicationSupportDirectory.appending(
    path: "FlowLocal/Models", directoryHint: .isDirectory)

  // Core ML's compiled format may change with the OS.
  public static let modelURL: URL = {
    let os = ProcessInfo.processInfo.operatingSystemVersion
    let version = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    return directory.appending(
      path: "voxlingua107-\(revision.prefix(8))-\(version).mlmodelc", directoryHint: .isDirectory)
  }()

  public static var installed: Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: modelURL.path, isDirectory: &isDirectory)
      && isDirectory.boolValue
  }

  private enum Failure: String, LocalizedError {
    case response = "the language detector download failed. check your connection and try again."
    case integrity = "the language detector failed verification. download it again."
    case storage = "could not save the language detector. check available storage and try again."
    case compilation = "could not prepare the language detector on this device."

    var errorDescription: String? { rawValue }
  }

  public static func install() async throws {
    try Task.checkCancellation()
    guard !installed else { return }
    let fm = FileManager.default
    do {
      var folder = directory
      try fm.createDirectory(
        at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      var metadata = URLResourceValues()
      metadata.isExcludedFromBackup = true
      try folder.setResourceValues(metadata)

      let staging = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
      defer { try? fm.removeItem(at: staging) }
      let package = staging.appending(path: "Detector.mlpackage", directoryHint: .isDirectory)
      try await downloadPackage(to: package)
      try Task.checkCancellation()
      let compiled = try await MLModel.compileModel(at: package)
      defer { try? fm.removeItem(at: compiled) }
      try Task.checkCancellation()

      // Stage on the destination volume so the final rename publishes the entire model at once.
      let ready = staging.appending(path: modelURL.lastPathComponent, directoryHint: .isDirectory)
      try fm.moveItem(at: compiled, to: ready)
      try Task.checkCancellation()
      try fm.moveItem(at: ready, to: modelURL)

      let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      for file in files ?? []
      where file.lastPathComponent.hasPrefix("voxlingua107-") && file.pathExtension == "mlmodelc"
        && file.lastPathComponent != modelURL.lastPathComponent {
        try? fm.removeItem(at: file)
      }
    } catch is URLError {
      try Task.checkCancellation()
      throw Failure.response
    } catch is MLModelError {
      try Task.checkCancellation()
      throw Failure.compilation
    } catch is CocoaError {
      throw Failure.storage
    }
  }

  private static func downloadPackage(to package: URL) async throws {
    let data = package.appending(path: "Data/com.apple.CoreML", directoryHint: .isDirectory)
    let weights = data.appending(path: "weights", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: weights, withIntermediateDirectories: true)
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    try await assemble(
      ["Manifest.json"], at: package.appending(path: "Manifest.json"), using: session,
      checksum: "9de21746c331e5d9d4f0c4d0fb599bf1f3b8c762582db9fc8070b29a839a2365")
    try await assemble(
      ["model.mlmodel"], at: data.appending(path: "model.mlmodel"), using: session,
      checksum: "ad9b34f87a1408c084b15d508d61037e6c9ee426efc313171ba956a852898c47")
    try await assemble(
      ["aa", "ab", "ac", "ad", "ae", "af"].map { "weight.bin.part-" + $0 },
      at: weights.appending(path: "weight.bin"), using: session,
      checksum: "23879cb90447347c56f949f6562372a8795814f5ca629a85b1c6a80dc9bf3eb7")
  }

  private static func assemble(
    _ parts: [String], at file: URL, using session: URLSession, checksum: String
  ) async throws {
    try Data().write(to: file)
    let output = try FileHandle(forWritingTo: file)
    defer { try? output.close() }
    var hash = SHA256()
    for part in parts {
      try Task.checkCancellation()
      let (temp, response) = try await session.download(from: source.appending(path: part))
      defer { try? FileManager.default.removeItem(at: temp) }
      guard let http = response as? HTTPURLResponse, http.statusCode == 200,
        http.url?.scheme == "https"
      else { throw Failure.response }
      let input = try FileHandle(forReadingFrom: temp)
      defer { try? input.close() }
      while let block = try input.read(upToCount: 1024 * 1024), !block.isEmpty {
        try Task.checkCancellation()
        hash.update(data: block)
        try output.write(contentsOf: block)
      }
    }
    guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == checksum else {
      throw Failure.integrity
    }
  }
}
