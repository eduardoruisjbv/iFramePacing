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
  let target: Double
  let submitted: Double
  let presented: Double
}
struct Stats {
  let intervals: [Double]
  let missing: Int
  let fps, jitter, p99: Double
  let late: Int
  init?(_ frames: [Sample], rate: Int) {
    let times = frames.map(\.presented).filter { $0 > 0 }.sorted()
    guard times.count > 2 else { return nil }
    let dt = zip(times.dropFirst(), times).map { ($0 - $1) * 1000 }
    let mean = dt.reduce(0, +) / Double(dt.count)
    guard mean > 0 else { return nil }
    intervals = dt
    missing = frames.count - times.count
    fps = 1000 / mean
    jitter = sqrt(dt.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(dt.count))
    p99 = dt.sorted()[Int(ceil(0.99 * Double(dt.count))) - 1]
    late = dt.filter { $0 > 1500 / Double(rate) }.count
  }
}
