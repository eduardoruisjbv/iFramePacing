import SwiftUI
import UniformTypeIdentifiers

struct Preview: NSViewRepresentable {
  let surface: Surface
  func makeNSView(context: Context) -> Surface { surface }
  func updateNSView(_ view: Surface, context: Context) {}
}
@MainActor final class Lab: ObservableObject {
  let view = Surface(frame: NSRect(x: 0, y: 0, width: 700, height: 125))
  @Published var fps = 60
  @Published var seconds = 10
  @Published var variable = true
  @Published var running = false
  @Published var message = "Ready · Keep the window visible during a run."
  @Published var data = [Mode: [Sample]]()
  @Published var trace = [Double]()
  private var renderer: Renderer?
  @Published var results = [Mode: Stats]()
  @Published var selected = Mode.relative
  var reverse = false
  @Published var invalid = [Mode: String]()
  private var screenID: ObjectIdentifier?
  private var interruption: String?
  func checkWindow() {
    guard running, let window = view.window else { return }
    if !window.occlusionState.contains(.visible) || window.isMiniaturized {
      interruption = "Window hidden. Keep it visible and retry."
    } else if window.screen.map(ObjectIdentifier.init) != screenID {
      interruption = "Display changed. Restart on the chosen display."
    }
    if interruption != nil { stop() }
  }
  private var token = UUID()
  @Published private(set) var runRate = 60
  var auto = false
  func begin() {
    guard !running else { return }
    do {
      let engine = try Renderer(view.metal)
      renderer = engine
      let rate = fps
      let duration = seconds
      let load = variable
      runRate = rate
      let key = UUID()
      token = key
      running = true
      data = [:]
      results = [:]
      invalid = [:]
      interruption = nil
      trace = []
      let screen = view.window?.screen
      screenID = screen.map(ObjectIdentifier.init)
      message = "Starting…"
      let label =
        "\(screen?.localizedName ?? "Display") · up to \(screen?.maximumFramesPerSecond ?? 0) Hz"
      Task {
        for mode in reverse ? Array(Mode.allCases.reversed()) : Mode.allCases {
          guard !engine.cancelled else { break }
          message = "\(mode.rawValue) · \(label) · 1 s warm-up"
          trace = []
          selected = mode
          let frames = await Task.detached(priority: .userInitiated) {
            engine.run(mode, rate: rate, seconds: duration, variable: load) { i, s in
              Task { @MainActor in
                guard self.token == key, self.running, self.selected == mode else { return }
                self.trace = s
                self.message = "\(mode.rawValue) · \(label) · \(i+1) / \(rate*duration)"
              }
            }
          }.value
          if !engine.cancelled {
            data[mode] = frames
            invalid[mode] = validationIssue(frames, expected: rate * duration)
            if invalid[mode] == nil { results[mode] = Stats(frames, rate: rate) }
            trace = Array((results[mode]?.intervals ?? []).suffix(180))
          }
        }
        running = false
        message =
          engine.cancelled
          ? (interruption ?? "Stopped")
          : "\(label) · \(rate) FPS target · \(duration) s per pass · \(load ? "Variable" : "Steady") load"
        for m in Mode.allCases {
          if let problem = invalid[m] {
            print(m.rawValue, problem)
            message = "Incomplete run · " + problem + " · Retry with the window visible."
          } else if let a = data[m], let s = results[m] {
            print(
              m.rawValue, s.fps, s.jitter, s.p99, s.late, s.missing, a.count, s.skipped, s.worst,
              s.low, s.queueMedian ?? -1)
          } else if !engine.cancelled {
            message = "Insufficient presentations. Keep the window visible and retry."
          }
        }
        if auto {
          print(message)
          fflush(stdout)
          NSApp.terminate(nil)
        }
      }
    } catch { message = error.localizedDescription }
  }
  func stop() { renderer?.cancel() }

  func export() {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.commaSeparatedText]
    panel.nameFieldStringValue = "iFramePacing.csv"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    var csv = "pass,target_fps,frame,deadline_s,submitted_s,presented_s,interval_ms,skipped_slots\n"
    for m in Mode.allCases {
      var prev = 0.0
      for f in data[m] ?? [] {
        let dt = prev > 0 && f.presented > 0 ? String((f.presented - prev) * 1000) : ""
        csv +=
          "\(m.rawValue),\(runRate),\(f.index),\(f.target),\(f.submitted),\(f.presented),\(dt),\(f.skipped)\n"
        if f.presented > 0 { prev = f.presented }
      }
    }
    do { try csv.write(to: url, atomically: true, encoding: .utf8) } catch {
      message = error.localizedDescription
    }
  }
}
struct Dashboard: View {
  @ObservedObject var lab: Lab
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Label("iFramePacing", systemImage: "waveform.path.ecg").font(.title.bold())
        Spacer()
        Button("Window preview…") {
          let url = Bundle.main.bundleURL.appending(path: "Contents/Helpers/iFrameView.app")
          NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            if let error { DispatchQueue.main.async { lab.message = error.localizedDescription } }
          }
        }.disabled(lab.running)
        Button("Export CSV…") { lab.export() }.disabled(lab.running || lab.data.isEmpty)
        Button(lab.running ? "Stop" : "Compare") {
          if lab.running { lab.stop() } else { lab.begin() }
        }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
      }
      HStack {
        Picker("Target", selection: $lab.fps) {
          ForEach([30, 60, 75, 90, 120, 144], id: \.self) { Text("\($0) FPS").tag($0) }
        }.fixedSize()
        Picker("Per pass", selection: $lab.seconds) {
          ForEach([5, 10, 30, 60], id: \.self) { Text("\($0) s").tag($0) }
        }.fixedSize()
        Spacer()
        Toggle("Variable load", isOn: $lab.variable).toggleStyle(.switch)
      }.disabled(lab.running)
      Preview(surface: lab.view).frame(width: 700, height: 125).clipShape(
        RoundedRectangle(cornerRadius: 12))
      Text(lab.message).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
      HStack {
        Text("Presentation intervals").bold()
        Spacer()
        Picker("Trace", selection: $lab.selected) {
          ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.labelsHidden().pickerStyle(.segmented).fixedSize().disabled(lab.running)
          .onChange(of: lab.selected) {
            if !lab.running {
              lab.trace = Array((lab.results[lab.selected]?.intervals ?? []).suffix(180))
            }
          }
      }
      Canvas { ctx, size in
        let goal = 1000 / Double(lab.trace.isEmpty ? lab.fps : lab.runRate)
        let top = max(40, goal * 2.2)
        let y = { (v: Double) in size.height - 8 - min(v / top, 1) * (size.height - 16) }
        for n in [goal, goal * 2] {
          var line = Path()
          line.move(to: CGPoint(x: 48, y: y(n)))
          line.addLine(to: CGPoint(x: size.width, y: y(n)))
          ctx.stroke(
            line, with: .color(.secondary), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
          ctx.draw(
            Text(String(format: "%.2f", n)).font(.caption.monospacedDigit()),
            at: CGPoint(x: 23, y: y(n)))
        }
        var path = Path()
        for (i, v) in lab.trace.suffix(180).enumerated() {
          let p = CGPoint(x: 48 + Double(i) * (size.width - 48) / 179, y: y(v))
          if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        ctx.stroke(path, with: .color(.cyan), lineWidth: 2)
      }.frame(height: 105).padding(8).background(
        .quaternary, in: RoundedRectangle(cornerRadius: 10))
      Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
        GridRow {
          Text("Method")
          Text("FPS")
          Text("1% low")
          Text("Jitter")
          Text("P99")
          Text("Worst")
          Text("Queue")
          Text("Late")
          Text("Missing")
          Text("Skipped")
        }.foregroundStyle(.secondary)
        ForEach(Mode.allCases, id: \.self) { m in
          GridRow {
            Text(m.rawValue).bold()
            if let s = lab.results[m] {
              Text(String(format: "%.2f", s.fps))
              Text(String(format: "%.1f", s.low))
              Text(s.jitter < 0.001 ? "<0.001" : String(format: "%.3f", s.jitter))
              Text(String(format: "%.2f", s.p99))
              Text(String(format: "%.2f", s.worst))
              Text(s.queueMedian.map { String(format: "%.2f", $0) } ?? "—")
              Text("\(s.late)")
              Text("\(s.missing)")
              Text("\(s.skipped)")
            } else {
              if let issue = lab.invalid[m] {
                Text(issue).foregroundStyle(.orange).gridCellColumns(9)
              } else {
                ForEach(0..<9, id: \.self) { _ in Text("—") }
              }
            }
          }
        }
      }.font(.callout).monospacedDigit()
      Text(
        "Metal scene only · Intervals in ms · Queue estimates submission to presentation, not input latency. Aligned uses a warm-up timestamp. The chart shows the last 180 intervals."
      ).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
    }.padding(24).frame(width: 748)
  }
}
@main @MainActor final class App: NSObject, NSApplicationDelegate {
  static func main() {
    let app = NSApplication.shared
    let d = App()
    app.delegate = d
    withExtendedLifetime(d) { app.run() }
  }
  let lab = Lab()
  var window: NSWindow!
  func applicationDidFinishLaunching(_ n: Notification) {
    window = NSWindow(contentViewController: NSHostingController(rootView: Dashboard(lab: lab)))
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.title = "iFramePacing"
    window.center()
    for name in [
      NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeScreenNotification,
      NSWindow.didMiniaturizeNotification,
    ] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(windowChanged), name: name, object: window)
    }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    if CommandLine.arguments.contains("--benchmark") {
      lab.auto = true
      lab.reverse = CommandLine.arguments.contains("--reverse")
      lab.variable = !CommandLine.arguments.contains("--steady")
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.lab.begin() }
    }
  }
  @objc func windowChanged() { lab.checkWindow() }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
