import AppKit
import Metal
import QuartzCore

final class Surface: NSView {
  override func makeBackingLayer() -> CALayer { CAMetalLayer() }
  var metal: CAMetalLayer { layer as! CAMetalLayer }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    metal.device = MTLCreateSystemDefaultDevice()
    metal.pixelFormat = .bgra8Unorm
    metal.displaySyncEnabled = true
    metal.maximumDrawableCount = 2
    metal.drawableSize = CGSize(width: 1400, height: 250)
  }
  required init?(coder: NSCoder) { fatalError() }
}
enum Mode: String, CaseIterable {
  case relative = "Relative"
  case scheduled = "Scheduled"
  case aligned = "Aligned"
}
final class Renderer: @unchecked Sendable {
  let layer: CAMetalLayer
  let queue: MTLCommandQueue
  let pipeline: MTLRenderPipelineState
  let lock = NSLock()
  private var stopped = false
  func cancel() { lock.withLock { stopped = true } }
  var cancelled: Bool { lock.withLock { stopped } }
  init(_ layer: CAMetalLayer) throws {
    self.layer = layer
    guard let device = layer.device, let q = device.makeCommandQueue() else {
      throw NSError(domain: "Metal unavailable", code: 1)
    }
    queue = q
    let lib = try device.makeLibrary(
      source: """
        #include <metal_stdlib>
        using namespace metal;
        vertex float4 vertexMain(uint i [[vertex_id]]) {
          float2 p = float2((i<<1)&2,i&2);
          return float4(p*2.-1.,0.,1.);
        }
        fragment float4 fragmentMain(float4 xy [[position]],constant float &t [[buffer(0)]]) {
          float2 uv=xy.xy/float2(1400.,250.);
          float x=fract(uv.x-t*0.32);
          float grid=step(.972,fract(uv.x*36.))*0.09;
          float trail=exp(-16.*(1.-x));
          float3 c=float3(.026,.055,.11)+grid+float3(.07,.68,.91)*trail;
          c+=float3(.9,1.,1.)*step(.994,x);
          float d=length(float2((uv.x-.5)*5.6,uv.y-.5)-float2(1.65*sin(t*3.),.25*cos(t*3.)));
          c=mix(c,float3(1.,.67,.21),1.-smoothstep(.080,.092,d));
          return float4(c,1.);
        }
        """, options: nil)
    let desc = MTLRenderPipelineDescriptor()
    desc.vertexFunction = lib.makeFunction(name: "vertexMain")
    desc.fragmentFunction = lib.makeFunction(name: "fragmentMain")
    desc.colorAttachments[0].pixelFormat = layer.pixelFormat
    pipeline = try device.makeRenderPipelineState(descriptor: desc)
  }
  func run(
    _ mode: Mode, rate: Int, seconds: Int, variable: Bool,
    progress: @escaping @Sendable (Int, [Double]) -> Void
  ) -> [Sample] {
    let period = 1 / Double(rate)
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    let ticksPerSecond = 1e9 * Double(base.denom) / Double(base.numer)
    let start = CACurrentMediaTime()
    var cadence = Cadence(start: start, period: period)
    let count = rate * (seconds + 1)
    let book = Book()
    var last = start
    var anchored = false
    for i in 0..<count {
      if cancelled { break }
      autoreleasepool {
        // Anchor once during warm-up. Never chase individual late frames.
        if mode == .aligned && !anchored, let anchor = book.anchor {
          cadence = Cadence(start: anchor, period: period)
          anchored = true
        }
        let previousSlot = cadence.slot
        let deadline =
          mode == .relative
          ? last + period : cadence.reserve(now: CACurrentMediaTime() + min(period * 0.2, 0.001))
        let skipped = max(0, cadence.slot - previousSlot - 1)
        let wake: Double
        switch mode {
        case .relative: wake = deadline
        case .scheduled: wake = deadline - period * 0.82
        case .aligned: wake = deadline - period * (variable ? 0.90 : 0.48)
        }
        if i >= rate { book.expect(i - rate, deadline, skipped) }
        let delay = wake - CACurrentMediaTime()
        if delay > 0 { mach_wait_until(UInt64(wake * ticksPerSecond)) }
        last = CACurrentMediaTime()
        // Both passes replay identical deterministic CPU-side preparation delays.
        if variable {
          mach_wait_until(UInt64((last + period * Double((i * 37) % 17) / 32) * ticksPerSecond))
        }
        guard let drawable = layer.nextDrawable(), let cmd = queue.makeCommandBuffer() else {
          return
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.setRenderPipelineState(pipeline)
        var phase = Float(deadline - start)
        enc.setFragmentBytes(&phase, length: 4, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        let sent = CACurrentMediaTime()
        if i >= rate {
          let frame = i - rate
          book.add(
            Sample(index: frame, skipped: skipped, target: deadline, submitted: sent, presented: 0))
          drawable.addPresentedHandler { d in
            let sample = Sample(
              index: frame, skipped: skipped, target: deadline, submitted: sent,
              presented: d.presentedTime)
            book.finish(sample)
          }
        } else if mode == .aligned && !anchored {
          drawable.addPresentedHandler { d in book.note(d.presentedTime)
          }
        }
        if mode != .relative {
          cmd.present(drawable, atTime: mode == .aligned ? deadline - period * 0.21 : deadline)
        } else {
          cmd.present(drawable)
        }
        cmd.commit()
        if i >= rate && (i - rate) % max(rate / 10, 1) == 0 {
          progress(i - rate, book.trace(i - rate))
        }
      }
    }
    _ = book.group.wait(timeout: .now() + 1)
    return book.result()
  }
}
private final class Book: @unchecked Sendable {
  let group = DispatchGroup()
  private let lock = NSLock()
  private var frames = [Int: Sample]()
  private var first: Double?
  var anchor: Double? { lock.withLock { first } }
  func note(_ stamp: Double) { lock.withLock { if stamp > 0 && first == nil { first = stamp } } }
  func expect(_ i: Int, _ target: Double, _ skipped: Int) {
    lock.withLock {
      frames[i] = Sample(index: i, skipped: skipped, target: target, submitted: 0, presented: 0)
    }
  }
  func trace(_ end: Int) -> [Double] {
    let t = lock.withLock {
      (max(0, end - 182)...end).compactMap { frames[$0]?.presented }.filter { $0 > 0 }
    }
    return zip(t.dropFirst(), t).map { ($0 - $1) * 1000 }
  }
  func add(_ s: Sample) {
    group.enter()
    lock.withLock { frames[s.index] = s }
  }
  func finish(_ s: Sample) {
    lock.withLock { frames[s.index] = s }
    group.leave()
  }
  func result() -> [Sample] { lock.withLock { frames.values.sorted { $0.index < $1.index } } }
}
