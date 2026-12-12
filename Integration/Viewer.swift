import AppKit
import CoreImage
import FramePacingKit
import ScreenCaptureKit

final class Output: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
  struct Input {
    let image: CVPixelBuffer
    let number: Int
    let arrival: Double
  }
  private let lock = NSLock()
  private var latest: Input?
  private var received = 0
  var inputCount: Int { lock.withLock { received } }
  private var ended = false
  private var points = [(Double, Int, Double)]()
  private var skipped = 0, missing = 0
  let update: @Sendable (String) -> Void
  let failure: @Sendable (String) -> Void
  init(update: @escaping @Sendable (String) -> Void, failure: @escaping @Sendable (String) -> Void)
  {
    self.update = update
    self.failure = failure
  }
  func stop() {
    lock.withLock {
      ended = true
      latest = nil
    }
  }
  func stream(_ stream: SCStream, didStopWithError error: Error) {
    failure(error.localizedDescription)
  }
  func stream(
    _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard type == .screen, sampleBuffer.isValid,
      let list = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
        as? [[SCStreamFrameInfo: Any]],
      let raw = list.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw)
    else { return }
    if status == .idle { return }
    guard status == .complete, let pixel = sampleBuffer.imageBuffer else {
      lock.withLock { latest = nil }
      return
    }
    accept(pixel)
  }
  func accept(_ pixel: CVPixelBuffer) {
    lock.withLock {
      guard !ended else { return }
      received += 1
      latest = Input(image: pixel, number: received, arrival: CACurrentMediaTime())
    }
  }
  func record(_ time: Double, _ id: Int, _ elapsed: Double) {
    lock.withLock {
      if time > 0 { points.append((time, id, elapsed)) } else { missing += 1 }
    }
  }
  func report(_ aligned: Bool) {
    let (p, gaps, lost) = lock.withLock { () -> ([(Double, Int, Double)], Int, Int) in
      defer {
        points.removeAll(keepingCapacity: true)
        skipped = 0
        missing = 0
      }
      return (points, skipped, missing)
    }
    guard lost == 0, p.count > 1, let last = p.last,
      zip(p, p.dropFirst()).allSatisfy({ $0.0 < $1.0 })
    else {
      update("Incomplete measurements · \(lost) missing · keep preview visible")
      return
    }
    let hz = Double(p.count - 1) / (last.0 - p[0].0)
    let repeats = p.count - Set(p.map { $0.1 }).count
    let ages = p.map { $0.2 }.sorted()
    let text = String(
      format:
        "%@  ·  %.1f output FPS  ·  %d/%d repeats  ·  %d skipped  ·  %d missing  ·  %.1f ms median age",
      aligned ? "Aligned" : "Warming up", hz, repeats, p.count, gaps, lost, ages[ages.count / 2])
    update(text)
  }
  func render(_ layer: CAMetalLayer, rate: Int) {
    guard let gpu = layer.device, let queue = gpu.makeCommandQueue() else {
      failure("Metal unavailable")
      return
    }
    let ci = CIContext(mtlDevice: gpu, options: [.cacheIntermediates: false])
    let colors = CGColorSpaceCreateDeviceRGB()
    var pacer = AlignedPacer(fps: rate)
    var nextReport = CACurrentMediaTime() + 1
    var waiting = true
    while !lock.withLock({ ended }) {
      autoreleasepool {
        guard lock.withLock({ latest != nil }) else {
          if !waiting {
            update("Waiting for a frame…")
            waiting = true
          }
          Thread.sleep(forTimeInterval: 0.04)
          return
        }
        if waiting {
          pacer = AlignedPacer(fps: rate)
          waiting = false
        }
        let plan = pacer.next(variableLoad: true)
        plan.waitForStart()
        guard let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer(),
          let source = lock.withLock({ latest })
        else { return }
        let texture = drawable.texture
        let bounds = CGRect(x: 0, y: 0, width: texture.width, height: texture.height)
        let input = CIImage(cvPixelBuffer: source.image)
        let scale = min(bounds.width / input.extent.width, bounds.height / input.extent.height)
        let transform = CGAffineTransform(
          translationX: (bounds.width - input.extent.width * scale) / 2,
          y: (bounds.height - input.extent.height * scale) / 2
        ).scaledBy(x: scale, y: scale)
        let frame = input.transformed(by: transform).composited(
          over: CIImage(color: .black).cropped(to: bounds))
        ci.render(frame, to: texture, commandBuffer: buffer, bounds: bounds, colorSpace: colors)
        let id = source.number
        let arrival = source.arrival
        lock.withLock { skipped += plan.skipped }
        drawable.addPresentedHandler { [weak self] d in
          self?.record(d.presentedTime, id, (d.presentedTime - arrival) * 1000)
        }
        pacer.present(drawable, on: buffer, plan: plan)
        buffer.commit()
        if CACurrentMediaTime() >= nextReport {
          report(pacer.aligned)
          nextReport = CACurrentMediaTime() + 1
        }
      }
    }
  }
}

final class CanvasView: NSView {
  override func makeBackingLayer() -> CALayer { CAMetalLayer() }
  var metal: CAMetalLayer { layer as! CAMetalLayer }
}

@main
final class Viewer: NSObject, NSApplicationDelegate, SCContentSharingPickerObserver,
  @unchecked Sendable
{
  static func main() {
    let app = NSApplication.shared
    let delegate = Viewer()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
  let picker = SCContentSharingPicker.shared
  let canvas = CanvasView()
  let info = NSTextField(
    labelWithString: "Choose one window. Preview only · no audio, recording or network.")
  let button = NSButton()
  let rate = NSPopUpButton()
  let source = NSPopUpButton()
  var game: GameSource? { GameSource.allCases.first { $0.rawValue == source.titleOfSelectedItem } }
  var watch: Task<Void, Never>?
  var boundPID: pid_t?
  var boundWindow: CGWindowID?
  @objc func sourceChanged() {
    button.title = game == nil ? "Choose window…" : "Start auto preview"
    info.stringValue =
      game == nil
      ? "Choose one window. Preview only."
      : "Start before the match, then switch to the fullscreen game. The launcher is ignored."
    UserDefaults.standard.set(source.titleOfSelectedItem, forKey: "source")
  }
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 960, height: 624),
    styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
  var stream: SCStream?
  var output: Output?
  var session = UUID()
  var testTimer: Timer?
  func applicationDidFinishLaunching(_ n: Notification) {
    window.title = "iFrameView · External presentation"
    window.minSize = NSSize(width: 800, height: 470)
    let root = window.contentView!
    button.title = "Choose window…"
    button.bezelStyle = .rounded
    button.target = self
    button.action = #selector(toggle)
    rate.addItems(withTitles: ["60 FPS", "30 FPS", "120 FPS"])
    source.addItems(withTitles: GameSource.allCases.map(\.rawValue) + ["Manual window"])
    source.target = self
    source.action = #selector(sourceChanged)
    if let last = UserDefaults.standard.string(forKey: "source") {
      source.selectItem(withTitle: last)
    }
    sourceChanged()
    let note = NSTextField(
      labelWithString: "Preview only · play in the game.")
    note.textColor = .secondaryLabelColor
    let bar = NSStackView(views: [source, button, rate, note])
    bar.spacing = 14
    for view in [bar, canvas, info] {
      view.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(view)
    }
    NSLayoutConstraint.activate([
      bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
      bar.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
      canvas.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      canvas.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      canvas.topAnchor.constraint(equalTo: root.topAnchor, constant: 46),
      canvas.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -35),
      info.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
      info.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -12),
      info.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -9),
    ])
    canvas.wantsLayer = true
    let layer = canvas.metal
    layer.device = MTLCreateSystemDefaultDevice()
    layer.framebufferOnly = false
    layer.maximumDrawableCount = 2
    layer.displaySyncEnabled = true
    layer.drawableSize = CGSize(width: 1280, height: 720)
    canvas.isHidden = true
    var config = SCContentSharingPickerConfiguration()
    config.allowedPickerModes = [.singleWindow]
    config.excludedBundleIDs = [Bundle.main.bundleIdentifier!]
    config.allowsChangingSelectedContent = false
    picker.defaultConfiguration = config
    if !CommandLine.arguments.contains("--self-test") {
      picker.add(self)
      picker.isActive = true
    }
    window.center()
    if GameSource.allCases.contains(where: {
      $0.bundleID == NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }) {
      window.orderBack(nil)
    } else {
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
    if CommandLine.arguments.contains("--self-test") { test() }
  }
  private var fixture: NSWindow?
  func test() {
    let source = NSWindow(
      contentRect: NSRect(x: 50, y: 80, width: 320, height: 180), styleMask: [.titled],
      backing: .buffered, defer: false)
    source.title = "iFrameView · 30 Hz test source"
    source.backgroundColor = .black
    let strip = NSView(frame: NSRect(x: 0, y: 0, width: 24, height: 180))
    strip.wantsLayer = true
    strip.layer?.backgroundColor = NSColor.cyan.cgColor
    source.contentView?.addSubview(strip)
    fixture = source
    source.orderFront(nil)
    let start = CACurrentMediaTime()
    testTimer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { _ in
      let t = CACurrentMediaTime() - start
      strip.setFrameOrigin(NSPoint(x: (t * 140).truncatingRemainder(dividingBy: 295), y: 0))
    }
    Task { @MainActor in
      do {
        try await Task.sleep(nanoseconds: 500_000_000)
        let own = try await SCShareableContent.currentProcess
        guard let item = own.windows.first(where: { Int($0.windowID) == source.windowNumber })
        else {
          print("Test window missing")
          exit(1)
        }
        begin(SCContentFilter(desktopIndependentWindow: item))
        try await Task.sleep(nanoseconds: 12_000_000_000)
        let count = output?.inputCount ?? 0
        print("Received", count, "frames from the local fixture")
        if count < 5 {
          print(info.stringValue)
          exit(1)
        }
        NSApp.terminate(nil)
      } catch {
        print(error)
        exit(1)
      }
    }
  }
  @objc func toggle() {
    if stream != nil || watch != nil {
      stop("Stopped. No window is being captured.")
      return
    }
    guard let game else {
      picker.present(using: .window)
      return
    }
    guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
      info.stringValue =
        "Allow iFrameView in Privacy & Security → Screen & System Audio Recording, then reopen it."
      return
    }
    source.isEnabled = false
    rate.isEnabled = false
    button.title = "Stop waiting"
    info.stringValue = "Waiting for " + game.rawValue + " to be in front…"
    watch = Task { @MainActor [weak self] in
      var lastCount = 0
      var stale = 0
      while !Task.isCancelled, let self {
        let app = NSWorkspace.shared.frontmostApplication
        if let pid = self.boundPID, !game.processes.contains(pid) {
          self.stop("Game process exited. Start again for the next session.")
          return
        }
        if app?.bundleIdentifier == game.bundleID {
          let count = self.output?.inputCount ?? 0
          stale = count == lastCount ? stale + 1 : 0
          lastCount = count
          if self.stream == nil || stale >= 3 {
            do {
              let match = try await game.resolve()
              guard !Task.isCancelled else { return }
              if let w = match, w.isOnScreen, let pid = w.owningApplication?.processID,
                NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
              {
                if self.boundWindow != w.windowID || stale >= 6 {
                  self.boundPID = pid
                  self.boundWindow = w.windowID
                  self.begin(SCContentFilter(desktopIndependentWindow: w))
                  self.window.title = "iFrameView · " + game.rawValue + " · PID " + String(pid)
                  stale = 0
                  lastCount = 0
                }
              } else if self.stream == nil {
                self.info.stringValue = "Waiting for the game window…"
              }
            } catch {
              if !Task.isCancelled { self.stop(error.localizedDescription) }
              return
            }
          }
        } else if self.stream != nil {
          let total = self.output?.inputCount ?? 0
          self.resetStream()
          self.boundWindow = nil
          self.info.stringValue =
            "Paused · \(total) samples received. Switch back to " + game.rawValue + " to resume."
          self.button.title = "Stop waiting"
        }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
      }
    }
  }
  func stop(_ reason: String) {
    watch?.cancel()
    watch = nil
    boundPID = nil
    boundWindow = nil
    resetStream()
    window.title = "iFrameView · External presentation"
    source.isEnabled = true
    sourceChanged()
    rate.isEnabled = true
    info.stringValue = reason
  }
  func resetStream() {
    session = UUID()
    output?.stop()
    output = nil
    stream?.stopCapture(completionHandler: { _ in })
    stream = nil
    canvas.isHidden = true
  }
  func begin(_ filter: SCContentFilter) {
    resetStream()
    source.isEnabled = false
    info.stringValue = "Starting preview…"
    let ticket = session
    let fps = [60, 30, 120][rate.indexOfSelectedItem]
    let worker = Output(
      update: { [weak self] text in
        DispatchQueue.main.async {
          if self?.session == ticket {
            self?.info.stringValue = text
            if self?.fixture != nil {
              print(text)
              fflush(stdout)
            }
          }
        }
      },
      failure: { [weak self] error in
        DispatchQueue.main.async { if self?.session == ticket { self?.stop(error) } }
      })
    let config = SCStreamConfiguration()
    let rect = filter.contentRect
    let scale = min(
      CGFloat(filter.pointPixelScale), 1920 / max(rect.width, 1), 1080 / max(rect.height, 1))
    config.width = max(2, Int(rect.width * scale) / 2 * 2)
    config.height = max(2, Int(rect.height * scale) / 2 * 2)
    config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.showsCursor = false
    config.capturesAudio = false
    config.queueDepth = 3
    let stream = SCStream(filter: filter, configuration: config, delegate: worker)
    do {
      try stream.addStreamOutput(
        worker, type: .screen,
        sampleHandlerQueue: DispatchQueue(label: "iFrameView.input", qos: .userInteractive))
      self.stream = stream
      output = worker
      rate.isEnabled = false
      button.title = "Stop preview"
      stream.startCapture { [weak self] error in
        DispatchQueue.main.async {
          guard let self, self.session == ticket else { return }
          if let error {
            self.stop(error.localizedDescription)
            return
          }
          self.canvas.isHidden = false
          let layer = self.canvas.metal
          DispatchQueue.global(qos: .userInitiated).async { worker.render(layer, rate: fps) }
        }
      }
    } catch { stop(error.localizedDescription) }
  }
  func contentSharingPicker(
    _ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?
  ) { DispatchQueue.main.async { if self.watch == nil { self.begin(filter) } } }
  func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {}
  func contentSharingPickerStartDidFailWithError(_ error: Error) {
    DispatchQueue.main.async { self.stop(error.localizedDescription) }
  }
  func applicationWillTerminate(_ n: Notification) {
    stop("Stopped")
    picker.remove(self)
    picker.isActive = false
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
