import AppKit

let appPIDs = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "local.hiddenisland.app").map(\.processIdentifier))
guard !appPIDs.isEmpty else { fputs("HiddenIsland is not running\n", stderr); exit(1) }
let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).filter {
    guard let pid = $0[kCGWindowOwnerPID as String] as? Int32 else { return false }
    return appPIDs.contains(pid)
}
var frames: [CGRect] = []
var levels: [Int] = []
for window in windows {
    let level = window[kCGWindowLayer as String] as? Int ?? 0
    guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
          let rect = CGRect(dictionaryRepresentation: bounds) else { continue }
    print("level=\(level) bounds=\(NSStringFromRect(rect))")
    if level > 0 { frames.append(rect); levels.append(level) }
}
if CommandLine.arguments.contains("--require-island") {
    guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }),
          let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else {
        fputs("No notch screen available\n", stderr); exit(1)
    }
    let top = (NSScreen.screens.first?.frame.maxY ?? 0) - screen.frame.maxY
    let correct = frames.count == 1 && levels.allSatisfy { $0 > NSWindow.Level.statusBar.rawValue } && frames.allSatisfy {
        abs($0.minY - top) < 1 && abs($0.height - screen.safeAreaInsets.top) < 1 &&
        $0.width <= right.minX - left.maxX + 148 && $0.minX < left.maxX && $0.maxX > right.minX
    }
    guard correct else { fputs("FAIL: island must be one continuous surface spanning the notch, at top safe-area height and above the menu bar\n", stderr); exit(1) }
    print("PASS: one continuous compact island at the physical notch height and above the menu bar; no separated wings or lower strip")
}
if CommandLine.arguments.contains("--require-idle") {
    guard frames.isEmpty else { fputs("FAIL: idle app must have no floating panels\n", stderr); exit(1) }
    print("PASS: running app has no idle island surface")
}
if CommandLine.arguments.contains("--require-expanded") {
    guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) else { exit(1) }
    let top = (NSScreen.screens.first?.frame.maxY ?? 0) - screen.frame.maxY
    let correct = frames.count == 1 && levels.allSatisfy { $0 > NSWindow.Level.statusBar.rawValue } && frames.allSatisfy {
        abs($0.minY - top) < 1 && abs($0.width - min(360, screen.frame.width)) < 1 &&
        $0.height > screen.safeAreaInsets.top && $0.height <= screen.safeAreaInsets.top + 284
    }
    guard correct else { fputs("FAIL: expanded island must be one top-anchored window\n", stderr); exit(1) }
    print("PASS: expanded content shares one continuous top-anchored island window")
}
