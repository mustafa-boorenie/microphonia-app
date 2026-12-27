import Foundation
import llama

/// Only the host app loads weights. One serial decoder, no HTTP service or conversation history.
public actor LocalDecoder {
  public static let shared = LocalDecoder()
  private var session: Session?
  private var idle: Task<Void, Never>?
  // Size and date of each file already hashed, so reloading doesn't hash it again.
  private var verified = [URL: String]()
  #if os(macOS)
    private static let keepLoaded = Duration.seconds(600)
    // Ten idle minutes is too long to hold the weights when other apps need the memory.
    private let pressure = DispatchSource.makeMemoryPressureSource(
      eventMask: [.warning, .critical])
  #else
    private static let keepLoaded = Duration.seconds(45)
  #endif
  private init() {
    // Framework errors may contain prompt fragments or local paths.
    llama_log_set({ _, _, _ in }, nil)
    // ggml's Metal residency heartbeat wakes an idle process 200 times a second, even after
    // the model is unloaded.
    setenv("GGML_METAL_NO_RESIDENCY", "1", 1)
    #if os(Linux)
      ggml_backend_load_all()
    #endif
    llama_backend_init()
    #if os(macOS)
      pressure.setEventHandler { Task { await LocalDecoder.shared.unload() } }
      pressure.activate()
    #endif
  }

  public func unload() {
    idle?.cancel()
    idle = nil
    session = nil
  }

  /// Loads the weights while the user is still speaking, so generation can start at once.
  public func warm(model: URL) {
    idle?.cancel()
    defer { armIdle() }
    // A failure here surfaces again from generate.
    try? load(model).prime()
  }

  public func generate(_ prompt: String, model: URL, deadline: TimeInterval = .infinity) throws
    -> String
  {
    idle?.cancel()
    defer { armIdle() }
    try Task.checkCancellation()
    guard ProcessInfo.processInfo.systemUptime < deadline else { throw CancellationError() }
    return try load(model).complete(prompt, deadline: deadline)
  }

  private func armIdle() {
    idle = Task {
      do { try await Task.sleep(for: Self.keepLoaded) } catch { return }
      // Cancelled while waiting for the decoder that was busy with a newer request.
      if !Task.isCancelled { unload() }
    }
  }

  private func load(_ model: URL) throws -> Session {
    if let session, session.url == model { return session }
    session = nil
    #if canImport(CryptoKit)
      let values = try FileManager.default.attributesOfItem(atPath: model.path)
      let stamp = "\(values[.size] ?? "") \(values[.modificationDate] ?? "")"
      if verified[model] != stamp {
        try ModelStore.verify(model)
        verified[model] = stamp
      }
    #endif
    let loaded = try Session(model)
    session = loaded
    return loaded
  }
}

private enum Failure: Error { case load, capacity, decode }

private final class Session {
  let url: URL
  let model: OpaquePointer
  let context: OpaquePointer
  let vocab: OpaquePointer
  let batch: OpaquePointer
  let batchSize = 256

  init(_ url: URL) throws {
    self.url = url
    var weights = llama_model_default_params()
    var options = llama_context_default_params()
    options.n_ctx = 3072
    options.n_batch = UInt32(batchSize)
    options.n_ubatch = UInt32(batchSize)
    // Only the last prompt token and one generated token require logits.
    options.n_outputs_max = 1
    options.n_outputs_max_per_seq = 1
    options.n_threads = Int32(min(4, ProcessInfo.processInfo.activeProcessorCount))
    options.n_threads_batch = options.n_threads
    #if os(macOS)
      weights.n_gpu_layers = 99
    #else
      // iOS can suspend or terminate background clients submitting Metal commands.
      weights.n_gpu_layers = 0
      // Avoid retaining extra repacked copies of the mapped weights on CPU.
      weights.use_extra_bufts = false
      options.offload_kqv = false
      options.op_offload = false
    #endif
    guard let m = llama_model_load_from_file(url.path, weights) else { throw Failure.load }
    guard let v = llama_model_get_vocab(m), let c = llama_init_from_model(m, options) else {
      llama_model_free(m)
      throw Failure.load
    }
    guard let b = llama_batch_ext_init(c) else {
      llama_free(c)
      llama_model_free(m)
      throw Failure.load
    }
    model = m
    context = c
    vocab = v
    batch = b
  }

  deinit {
    llama_batch_ext_free(batch)
    llama_free(context)
    llama_model_free(model)
  }

  // One token runs every layer, which brings all the weights back into the GPU's working set.
  func prime() throws {
    defer { llama_memory_clear(llama_get_memory(context), true) }
    var position: Int32 = 0
    llama_batch_ext_clear(batch)
    let index = llama_batch_ext_add_token(batch, 0, 0)
    guard index >= 0, llama_batch_ext_set_pos(batch, index, &position),
      llama_batch_ext_set_output_logits(batch, index, true),
      llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0
    else { throw Failure.decode }
    llama_synchronize(context)
  }

  func complete(_ prompt: String, deadline: TimeInterval) throws -> String {
    let capacity = Int(llama_n_ctx(context))
    guard prompt.utf8.count <= 32_768 else { throw Failure.capacity }
    var ids = [llama_token](repeating: 0, count: capacity)
    let count = Int(
      llama_tokenize(vocab, prompt, Int32(prompt.utf8.count), &ids, Int32(capacity), false, true))
    guard count > 0, count + 32 < capacity else { throw Failure.capacity }
    guard let sampler = llama_sampler_init_greedy() else { throw Failure.load }
    defer {
      llama_sampler_free(sampler)
      llama_memory_clear(llama_get_memory(context), true)
    }
    var position: Int32 = 0
    func append(_ token: llama_token, output: Bool) throws {
      let index = llama_batch_ext_add_token(batch, 0, token)
      guard index >= 0, llama_batch_ext_set_pos(batch, index, &position),
        llama_batch_ext_set_output_logits(batch, index, output)
      else { throw Failure.decode }
      position += 1
    }
    func decode() throws {
      try Task.checkCancellation()
      guard ProcessInfo.processInfo.systemUptime < deadline else { throw CancellationError() }
      guard llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else {
        throw Failure.decode
      }
    }
    for start in stride(from: 0, to: count, by: batchSize) {
      llama_batch_ext_clear(batch)
      for i in start..<min(start + batchSize, count) {
        try append(ids[i], output: i == count - 1)
      }
      try decode()
    }
    var bytes = [UInt8]()
    var piece = [CChar](repeating: 0, count: 512)
    for _ in 0..<min(capacity - count, count + 64) {
      let id = llama_sampler_sample(sampler, context, -1)
      if llama_vocab_is_eog(vocab, id) {
        guard let text = String(bytes: bytes, encoding: .utf8) else { throw Failure.decode }
        return text
      }
      let length = llama_token_to_piece(vocab, id, &piece, Int32(piece.count), 0, false)
      guard length > 0 else { throw Failure.decode }
      bytes.append(contentsOf: piece.prefix(Int(length)).map { UInt8(bitPattern: $0) })
      llama_batch_ext_clear(batch)
      try append(id, output: true)
      try decode()
    }
    throw Failure.capacity  // Never paste a truncated generation.
  }
}
