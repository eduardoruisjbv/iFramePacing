import Foundation
import Metal
import QuartzCore

public struct FramePlan: Sendable {
  public let deadline: Double
  public let skipped: Int
  public let wake: Double
  public let presentation: Double
  public func waitForStart() {
    var scale = mach_timebase_info_data_t()
    mach_timebase_info(&scale)
    if wake > CACurrentMediaTime() {
      mach_wait_until(UInt64(wake * 1e9 * Double(scale.denom) / Double(scale.numer)))
    }
  }
}

// One instance per render loop. Calls from a single rendering thread only.
// The host owns drawable acquisition, encoding and command buffer commit.
public final class AlignedPacer {
  private final class Reference: @unchecked Sendable {
    let lock = NSLock()
    var value: Double?
    func observe(_ t: Double) {
      lock.withLock { if t > 0 && t.isFinite && value == nil { value = t } }
    }
  }
  private let reference = Reference()
  private var start: Double
  private var slot = 0
  public private(set) var aligned = false
  public let period: Double
  public init(fps: Int, start: Double = CACurrentMediaTime()) {
    precondition((1...480).contains(fps) && start.isFinite && start >= 0)
    period = 1 / Double(fps)
    self.start = start
  }
  public func next(at now: Double = CACurrentMediaTime(), variableLoad: Bool = true) -> FramePlan {
    var reset = false
    if !aligned, let t = reference.lock.withLock({ reference.value }) {
      start = t
      slot = 0
      aligned = true
      reset = true
    }
    let previous = slot
    slot = max(slot + 1, Int(ceil((now + min(period * 0.2, 0.001) - start) / period)))
    let target = start + Double(slot) * period
    return FramePlan(
      deadline: target, skipped: reset ? 0 : max(0, slot - previous - 1),
      wake: target - period * (variableLoad ? 0.90 : 0.48), presentation: target - period * 0.21)
  }
  public func present(_ drawable: MTLDrawable, on buffer: MTLCommandBuffer, plan: FramePlan) {
    if !aligned {
      let ref = reference
      drawable.addPresentedHandler { ref.observe($0.presentedTime) }
    }
    buffer.present(drawable, atTime: plan.presentation)
  }
}
