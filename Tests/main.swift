import Foundation
import FramePacingKit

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
var gaps = frames
gaps[10] = Sample(index: 10, skipped: 2, target: 0, submitted: 0, presented: 0)
let missed = Stats(gaps, rate: 60)!
precondition(missed.skipped == 2 && missed.missing == 1 && missed.late == 1)
precondition(abs(missed.worst - 1000 / 30) < 1e-7 && missed.low < stable.low)
precondition(Stats(Array(frames.reversed()), rate: 60) == nil)
precondition(Stats(frames, rate: 0) == nil)
let queued = frames.map {
  Sample(index: $0.index, target: 0, submitted: $0.presented - 0.008, presented: $0.presented)
}
precondition(abs(Stats(queued, rate: 60)!.queueMedian! - 8) < 1e-7)
print("Missing, skipped, tail latency, ordering and queue checks passed")
precondition(validationIssue(frames, expected: 121) == nil)
precondition(validationIssue(gaps, expected: 121) != nil)
precondition(validationIssue(Array(frames.reversed()), expected: 121) != nil)
precondition(validationIssue([], expected: 600) != nil)
let pacer = AlignedPacer(fps: 60, start: 1)
let first = pacer.next(at: 1)
precondition(abs(first.deadline - 1 - 1 / 60) < 0.000001 && first.wake < first.presentation)
let delayed = pacer.next(at: 1.08)
precondition(delayed.skipped == 3 && delayed.deadline > 1.08)
print("FramePacingKit checks passed")
