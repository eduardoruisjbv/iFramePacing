import Foundation

struct Cadence {
  let start: Double
  let period: Double
  private(set) var slot = 0
  mutating func reserve(now: Double) -> Double {
    slot = max(slot + 1, Int(ceil((now - start) / period)))
    return start + Double(slot) * period
  }
}
struct Sample {
  let index: Int
  var skipped = 0
  let target: Double
  let submitted: Double
  let presented: Double
}
struct Stats {
  let intervals: [Double]
  let missing: Int
  let fps, jitter, p99: Double
  let late, skipped: Int
  let low, worst: Double
  let queueMedian: Double?
  init?(_ frames: [Sample], rate: Int) {
    guard rate > 0 else { return nil }
    let valid = frames.filter { $0.presented.isFinite && $0.presented > 0 }
    let times = valid.map(\.presented)
    guard zip(times, times.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
    let queue = valid.filter { $0.submitted > 0 && $0.presented >= $0.submitted }.map {
      ($0.presented - $0.submitted) * 1000
    }.sorted()
    queueMedian = queue.isEmpty ? nil : queue[queue.count / 2]
    skipped = frames.reduce(0) { $0 + $1.skipped }
    guard times.count > 2 else { return nil }
    let dt = zip(times.dropFirst(), times).map { ($0 - $1) * 1000 }
    let mean = dt.reduce(0, +) / Double(dt.count)
    guard mean > 0 else { return nil }
    intervals = dt
    missing = frames.count - times.count
    fps = 1000 / mean
    jitter = sqrt(dt.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(dt.count))
    let ordered = dt.sorted()
    let tail = ordered.suffix(Int(ceil(Double(dt.count) * 0.01)))
    low = 1000 * Double(tail.count) / tail.reduce(0, +)
    worst = ordered.last!
    p99 = ordered[Int(ceil(0.99 * Double(dt.count))) - 1]
    late = dt.filter { $0 > 1500 / Double(rate) }.count
  }
}

func validationIssue(_ frames: [Sample], expected: Int) -> String? {
  let valid = frames.filter { $0.presented.isFinite && $0.presented > 0 }
  guard valid.count == expected, frames.count == expected else {
    return "Missing \(max(0,expected-valid.count)) of \(expected) timestamps"
  }
  guard zip(valid, valid.dropFirst()).allSatisfy({ $0.presented < $1.presented }) else {
    return "Repeated or out-of-order timestamps"
  }
  return nil
}
