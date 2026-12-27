import CryptoKit
import Foundation

/// Only explicit installation makes a network request. No user input enters this URL.
public enum ModelStore {
  private struct Model {
    let repository, revision, filename: String
    let size: Int
    let checksum: String
    var page: URL { URL(string: "https://huggingface.co/OpenWhispr/" + repository)! }
    var file: URL { directory.appending(path: filename) }
    var installed: Bool {
      (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize == size
    }
  }

  private static let small = Model(
    repository: "openwhispr-text-edit-0.8b-GGUF",
    revision: "10d3c105d746f24f3ea7e18b151fef77ef62a39b",
    filename: "openwhispr-text-edit-0.8b-v1-Q4_K_M.gguf", size: 529_297_728,
    checksum: "ff8c0e370a6be9cc4e0cc7937fe2cc14a3257a657d73e72c688e6de5248733a2")
  #if os(macOS)
    // Fixes far more misheard words. Too heavy to run on the iPhone's CPU.
    private static let preferred = Model(
      repository: "openwhispr-text-edit-2b-GGUF",
      revision: "c4bd05d030210d4da0389a15e17e991e0d932c1b",
      filename: "openwhispr-text-edit-2b-v1-Q4_K_M.gguf", size: 1_274_396_960,
      checksum: "2e5df29a27a68d005b2fc32cc65c879f36b0f3cedf1d38f2e82bc838b6723f98")
    public static let downloadSize = "1.3 GB"
  #else
    private static let preferred = small
    public static let downloadSize = "529 MB"
  #endif

  private static let directory = URL.applicationSupportDirectory.appending(
    path: "FlowLocal/Models", directoryHint: .isDirectory)
  public static var page: URL { preferred.page }
  public static var installedPreferredFile: URL? { preferred.installed ? preferred.file : nil }
  // The smaller model keeps working until the preferred one has been downloaded.
  public static var file: URL {
    preferred.installed || !small.installed ? preferred.file : small.file
  }
  public static var installed: Bool { preferred.installed || small.installed }
  public static var upgradable: Bool { !preferred.installed && small.installed }

  public enum Failure: LocalizedError {
    case response, integrity

    public var errorDescription: String? {
      switch self {
      case .response: return "the model download failed. check your connection and try again."
      case .integrity: return "the model did not match the published checksum. download it again."
      }
    }
  }

  static func verify(_ url: URL) throws {
    let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
    guard let model = [preferred, small].first(where: { $0.size == bytes }) else {
      throw Failure.integrity
    }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hash = SHA256()
    while let block = try handle.read(upToCount: 1024 * 1024), !block.isEmpty {
      try Task.checkCancellation()
      hash.update(data: block)
    }
    guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == model.checksum else {
      throw Failure.integrity
    }
  }

  public static func download() async throws {
    let model = preferred
    let url = model.page.appending(path: "resolve/\(model.revision)/\(model.filename)")
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let (temp, response) = try await session.download(from: url)
    defer { try? FileManager.default.removeItem(at: temp) }
    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
      http.url?.scheme == "https"
    else { throw Failure.response }
    try verify(temp)
    try Task.checkCancellation()
    let fm = FileManager.default
    var folder = directory
    try fm.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    var metadata = URLResourceValues()
    metadata.isExcludedFromBackup = true
    try folder.setResourceValues(metadata)
    if fm.fileExists(atPath: model.file.path) {
      _ = try fm.replaceItemAt(model.file, withItemAt: temp)
    } else {
      try fm.moveItem(at: temp, to: model.file)
    }
    await LocalDecoder.shared.unload()
    if small.file != model.file { try? fm.removeItem(at: small.file) }
  }

  public static func remove() async throws {
    await LocalDecoder.shared.unload()
    for file in Set([preferred.file, small.file])
    where FileManager.default.fileExists(atPath: file.path) {
      try FileManager.default.removeItem(at: file)
    }
  }
}
