import Foundation

// All distances are in key pitches. Keep only spellings in memory, not thousands of sampled paths.
struct SwipeDecoder {
  private struct Word {
    let text: String
    let rank: Int
  }
  private let buckets: [[Word]]

  private static let keys: [CGPoint] = {
    var keys = Array(repeating: CGPoint(x: 0, y: 0), count: 26)
    for (row, letters) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
      let inset = CGFloat(10 - letters.utf8.count) / 2
      for (column, byte) in letters.utf8.enumerated() {
        keys[Int(byte - 97)] = CGPoint(x: CGFloat(column) + inset, y: CGFloat(row))
      }
    }
    return keys
  }()

  init(words: String) {
    var buckets = Array(repeating: [Word](), count: 26 * 26)
    for (rank, line) in words.lowercased().utf8.split(whereSeparator: { $0 <= 32 }).enumerated() {
      guard let first = line.first, let last = line.last, line.allSatisfy({ (97...122).contains($0) })
      else { continue }
      let index = Int(first - 97) * 26 + Int(last - 97)
      buckets[index].append(Word(text: String(decoding: line, as: UTF8.self), rank: rank))
    }
    self.buckets = buckets
  }

  func candidates(for path: [CGPoint]) -> [String] {
    guard let start = path.first, let end = path.last else { return [] }
    var stroke = Stroke()
    var reach: CGFloat = 0
    for point in path {
      reach = max(reach, Self.squaredDistance(start, point))
      stroke.append(point, minimum: 0.2)
      guard stroke.length <= 90 else { return [] }
    }
    stroke.append(end)
    // A drift to the next key should still type the corrected letter.
    guard reach >= 1.3 * 1.3, stroke.length >= 1.5 else { return [] }

    let count = min(64, max(12, Int(stroke.length * 2.5)))
    var input = Array(repeating: start, count: count)
    stroke.sample(into: &input)
    let hits = Self.nextHits(input)
    var template = Array(repeating: start, count: count)
    var costs = Array(repeating: CGFloat.infinity, count: count + 1)
    var route = Stroke()
    var best: [(text: String, score: CGFloat)] = []

    for (first, key) in Self.keys.enumerated() {
      let down = Self.squaredDistance(start, key)
      guard down <= 0.72 else { continue }
      for (last, key) in Self.keys.enumerated() {
        let up = Self.squaredDistance(end, key)
        guard up <= 0.72 else { continue }
        words: for word in buckets[first * 26 + last] {
          route.vertices.removeAll(keepingCapacity: true)
          var sample = 0
          for byte in word.text.utf8 {
            let letter = Int(byte - 97)
            sample = hits[letter * count + sample]
            if sample == count { continue words }
            route.append(Self.keys[letter])
          }
          // Fingers cut corners, so allow more shortening than extra travel.
          guard route.length >= 1.5 else { continue }
          let ratio = stroke.length / route.length
          guard ratio >= 0.6, ratio <= 1.35 else { continue }
          route.sample(into: &template)
          guard let shape = Self.align(input, template, costs: &costs) else { continue }
          let prior = 0.012 * log1p(CGFloat(word.rank) / 32)
          let score = shape + 0.32 * (down + up) + 0.5 * (ratio - 1) * (ratio - 1) + prior
          guard score <= 0.45, best.count < 3 || score < best[2].score,
            !best.contains(where: { $0.text == word.text }) else { continue }
          let index = best.firstIndex { $0.score > score } ?? best.count
          best.insert((word.text, score), at: index)
          if best.count > 3 { best.removeLast() }
        }
      }
    }
    return best.map(\.text)
  }

  // Before doing a full alignment, check that the finger passed near the letters in order.
  // Each row maps a sample to the next visit to that key (or the end if there isn't one).
  private static func nextHits(_ input: [CGPoint]) -> [Int] {
    var hits = Array(repeating: input.count, count: keys.count * input.count)
    for (letter, key) in keys.enumerated() {
      var next = input.count
      for i in input.indices.reversed() {
        if squaredDistance(key, input[i]) <= 1.3 { next = i }
        hits[letter * input.count + i] = next
      }
    }
    return hits
  }

  private static func squaredDistance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let x = a.x - b.x, y = a.y - b.y
    return x * x + y * y
  }

  private struct Stroke {
    var vertices: [(point: CGPoint, distance: CGFloat)] = []
    var length: CGFloat { vertices.last?.distance ?? 0 }

    // Ignore touch jitter and adjacent repeated letters, but retain later returns to a key.
    mutating func append(_ point: CGPoint, minimum: CGFloat = 0) {
      var distance: CGFloat = 0
      if let last = vertices.last {
        let step = squaredDistance(last.point, point).squareRoot()
        guard step > minimum else { return }
        distance = last.distance + step
      }
      vertices.append((point, distance))
    }

    // Equal arc-length samples make the result independent of typing speed and event coalescing.
    func sample(into samples: inout [CGPoint]) {
      let stride = length / CGFloat(samples.count - 1)
      var next = 1
      for i in 0..<(samples.count - 1) {
        let distance = CGFloat(i) * stride
        while vertices[next].distance < distance { next += 1 }
        let a = vertices[next - 1], b = vertices[next]
        let t = (distance - a.distance) / (b.distance - a.distance)
        samples[i] = CGPoint(x: a.point.x + (b.point.x - a.point.x) * t,
                             y: a.point.y + (b.point.y - a.point.y) * t)
      }
      samples[samples.count - 1] = vertices[vertices.count - 1].point
    }
  }

  // Banded dynamic time warping: a rounded turn may come a few samples early or late, but
  // every part of both traces must match in order. Only the previous row is needed.
  private static func align(
    _ input: [CGPoint], _ template: [CGPoint], costs: inout [CGFloat]
  ) -> CGFloat? {
    let limit = 0.26 * CGFloat(input.count)
    for j in costs.indices { costs[j] = .infinity }
    costs[0] = 0
    for i in 1...input.count {
      let lower = max(1, i - 3), upper = min(input.count, i + 3)
      var diagonal = costs[lower - 1]
      costs[lower - 1] = .infinity
      var cheapest = CGFloat.infinity
      for j in lower...upper {
        let distance = squaredDistance(input[i - 1], template[j - 1])
        let step = min(diagonal, min(costs[j], costs[j - 1]) + 0.03)
        diagonal = costs[j]
        costs[j] = distance > 1.3 ? .infinity : step + distance
        cheapest = min(cheapest, costs[j])
      }
      if cheapest > limit { return nil }
    }
    return costs[input.count] <= limit ? costs[input.count] / CGFloat(input.count) : nil
  }
}
