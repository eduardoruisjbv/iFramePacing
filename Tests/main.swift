import Foundation

var clock = Cadence(start: 1, period: 1 / 60)
for i in 1...3600 { precondition(abs(clock.reserve(now: 1) - (1 + Double(i) / 60)) < 1e-8) }
precondition(clock.reserve(now: 61.04) >= 61.04 && clock.slot == 3603)
let frames = (0...120).map {
  Sample(index: $0, target: 0, submitted: 0, presented: 1 + Double($0) / 60)
}
let stable = Stats(frames, rate: 60)!
precondition(stable.jitter < 1e-8 && abs(stable.fps - 60) < 1e-8 && stable.late == 0)
let spike = Stats(frames.filter { $0.index != 5 }, rate: 60)!
precondition(spike.late == 1 && spike.jitter > 1)
precondition(Stats([], rate: 60) == nil)
print("Timing checks passed")
