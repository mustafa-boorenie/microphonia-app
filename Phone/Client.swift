import Foundation
import Synchronization

final class Client: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  static let shared = Client()
  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 8
    config.timeoutIntervalForResource = 15
    config.waitsForConnectivity = false
    return URLSession(configuration: config, delegate: shared, delegateQueue: nil)
  }()
  private struct TaskSlot {
    var task: URLSessionDataTask?
    var cancelled = false
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
  fileprivate func request(host: String, timeout: TimeInterval = 8) -> URLRequest? {
    guard let url = TailnetEndpoint.url(host), let token = Key.read() else { return nil }
    var req = URLRequest(url: url, timeoutInterval: timeout)
    req.httpMethod = "POST"
    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    return req
  }
  func send(_ message: Wire, host: String, timeout: TimeInterval = 8) async throws -> Reply {
    guard var req = request(host: host, timeout: timeout) else {
      throw Problem("pair your mac in settings first.")
    }
    req.httpBody = try JSONEncoder().encode(message)
    let (data, response) = try await perform(req, host: host, timeout: timeout)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else {
      throw Problem(TailnetFailure.describe(statusCode: status, host: host))
    }
    do {
      return try JSONDecoder().decode(Reply.self, from: data)
    } catch {
      throw Problem("couldn’t reach your mac. check your mac connection in settings.")
    }
  }

  // URLRequest.timeoutInterval only limits idle gaps; enforce a hard wall-clock deadline
  // and abort the underlying socket immediately on timeout or caller cancellation.
  private func perform(
    _ req: URLRequest, host: String, timeout: TimeInterval
  ) async throws -> (Data, URLResponse) {
    let slot = Mutex(TaskSlot())
    let cancelTask = {
      slot.withLock { state -> URLSessionDataTask? in
        state.cancelled = true
        defer { state.task = nil }
        return state.task
      }?.cancel()
    }
    return try await withThrowingTaskGroup(of: (Data, URLResponse).self) { group in
      group.addTask {
        try await withTaskCancellationHandler {
          try await withCheckedThrowingContinuation { continuation in
            let task = Self.session.dataTask(with: req) { data, response, error in
              slot.withLock { $0.task = nil }
              if let error {
                continuation.resume(throwing: error)
              } else if let data, let response {
                continuation.resume(returning: (data, response))
              } else {
                continuation.resume(throwing: URLError(.unknown))
              }
            }
            let shouldRun = slot.withLock { state -> Bool in
              if state.cancelled || Task.isCancelled { return false }
              state.task = task
              return true
            }
            if shouldRun {
              task.resume()
            } else {
              continuation.resume(throwing: CancellationError())
            }
          }
        } onCancel: {
          cancelTask()
        }
      }
      group.addTask {
        try await Task.sleep(for: .seconds(timeout))
        cancelTask()
        throw Problem(TailnetFailure.timedOut(host: host))
      }
      defer { group.cancelAll() }
      do {
        guard let result = try await group.next() else {
          throw Problem(TailnetFailure.timedOut(host: host))
        }
        return result
      } catch {
        if Task.isCancelled { throw CancellationError() }
        if error is Problem { throw error }
        throw Problem(TailnetFailure.describe(error, host: host))
      }
    }
  }

  // Bound even a chunked or compressed reply, without limiting normal note sync.
  fileprivate func cleanup(_ message: Wire, request: URLRequest) async throws -> Reply? {
    var req = request
    req.httpBody = try JSONEncoder().encode(message)
    try Task.checkCancellation()
    let (bytes, response) = try await Self.session.bytes(for: req)
    let task = bytes.task
    defer { task.cancel() }
    let limit = 32_768
    guard (response as? HTTPURLResponse)?.statusCode == 200,
      response.expectedContentLength <= limit
    else { return nil }
    return try await withTaskCancellationHandler {
      var data = Data()
      for try await byte in bytes {
        guard data.count < limit else { return nil }
        data.append(byte)
      }
      let reply = try JSONDecoder().decode(Reply.self, from: data)
      guard reply.ok, reply.id == message.id, reply.notes == nil,
        message.action == .cleanup || reply.cleaned == nil
      else { return nil }
      return reply
    } onCancel: {
      task.cancel()
    }
  }
}

final class MacCleanup: Sendable {
  private static var enabled: Bool {
    UserDefaults.standard.object(forKey: "preferMacCleanup") as? Bool ?? true
  }

  private static func paired(_ url: URL?) -> Bool {
    guard let url, let host = UserDefaults.standard.string(forKey: "macCleanupHost") else {
      return false
    }
    return TailnetEndpoint.url(host) == url
  }
  private let request: URLRequest
  private let style: Style
  private let preparation: Task<Reply?, Never>
  private struct Session {
    var until = TimeInterval.infinity
    var active: Task<Reply?, Never>?
  }
  private let session = Mutex(Session())

  init?(host: String, style: Style) {
    guard Self.enabled, style != .verbatim, style != .custom,
      let request = Client.shared.request(host: host), Self.paired(request.url)
    else { return nil }
    self.request = request
    self.style = style
    let end = ProcessInfo.processInfo.systemUptime + 1.3
    preparation = Task {
      await Self.exchange(Wire(action: .prepareCleanup), request: request, until: end)
    }
  }

  func cancel() {
    let active = session.withLock { state in
      state.until = 0
      return state.active
    }
    preparation.cancel()
    active?.cancel()
  }

  func candidate(_ text: String, deadline: TimeInterval) async -> String? {
    guard !Task.isCancelled, Self.enabled, text.utf8.count <= 16_384, text.count <= 1600,
      text.contains(where: { !$0.isWhitespace })
    else {
      cancel()
      return nil
    }
    let active = session.withLock { state -> Task<Reply?, Never>? in
      // Start the aggregate budget at the first segment, not when recording began.
      let now = ProcessInfo.processInfo.systemUptime
      state.until = min(state.until, now + 7, deadline - 2)
      guard state.until > now else { return nil }
      let end = min(state.until, now + 5)
      let task = Task { [request, style, preparation] in
        await Self.exchange(
          Wire(action: .cleanup, text: text, style: style), request: request, until: end,
          after: preparation)
      }
      state.active = task
      return task
    }
    guard let active else {
      cancel()
      return nil
    }
    let reply = await withTaskCancellationHandler {
      await active.value
    } onCancel: {
      self.cancel()
    }
    guard !Task.isCancelled, !active.isCancelled, let cleaned = reply?.cleaned,
      cleaned.utf8.count <= 16_384, cleaned.contains(where: { !$0.isWhitespace })
    else {
      cancel()
      return nil
    }
    return cleaned
  }

  // A request timeout only limits idle time. Race the entire exchange, including
  // any remaining wait for the no-text readiness probe, against a fixed deadline.
  private static func exchange(
    _ message: Wire, request: URLRequest, until end: TimeInterval,
    after preparation: Task<Reply?, Never>? = nil
  ) async -> Reply? {
    await withTaskGroup(of: Reply?.self) { group in
      group.addTask {
        if let preparation, await preparation.value == nil { return nil }
        guard !Task.isCancelled, enabled, paired(request.url),
          ProcessInfo.processInfo.systemUptime < end else {
          return nil
        }
        return try? await Client.shared.cleanup(message, request: request)
      }
      group.addTask {
        try? await Task.sleep(for: .seconds(end - ProcessInfo.processInfo.systemUptime))
        if !Task.isCancelled { preparation?.cancel() }
        return nil
      }
      defer { group.cancelAll() }
      guard let reply = await group.next(), ProcessInfo.processInfo.systemUptime < end else {
        return nil
      }
      return reply
    }
  }
}
