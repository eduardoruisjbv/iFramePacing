import AppKit
import ScreenCaptureKit

enum GameSource: String, CaseIterable {
  case league = "League of Legends"
  case wow = "World of Warcraft"
  var bundleID: String {
    switch self {
    case .league: return "com.riotgames.LeagueofLegends.GameClient"
    case .wow: return "com.blizzard.worldofwarcraft"
    }
  }
  var processes: Set<pid_t> {
    Set(
      NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter {
        !$0.isTerminated
      }.map(\.processIdentifier))
  }
  func find(in windows: [SCWindow], pids: Set<pid_t>) -> SCWindow? {
    let candidates = windows.filter { w in
      guard let owner = w.owningApplication else { return false }
      return pids.contains(owner.processID) && owner.bundleIdentifier == bundleID
        && w.frame.width >= 480 && w.frame.height >= 270 && w.windowLayer >= 0
    }
    return candidates.max { a, b in
      if a.isOnScreen != b.isOnScreen { return b.isOnScreen }
      if a.windowLayer == 0 && b.windowLayer != 0 { return false }
      if b.windowLayer == 0 && a.windowLayer != 0 { return true }
      let left = a.frame.width * a.frame.height
      let right = b.frame.width * b.frame.height
      if left != right { return left < right }
      return a.windowID > b.windowID
    }
  }
  func resolve() async throws -> SCWindow? {
    let pids = processes
    guard !pids.isEmpty else { return nil }
    let content = try await SCShareableContent.excludingDesktopWindows(
      true, onScreenWindowsOnly: false)
    return find(in: content.windows, pids: pids.intersection(processes))
  }
}
