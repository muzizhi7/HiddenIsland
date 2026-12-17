import AppKit

let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "local.hiddenisland.app").map(\.processIdentifier))
guard !pids.isEmpty, let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) else { exit(1) }
let top = (NSScreen.screens.first?.frame.maxY ?? 0) - screen.frame.maxY
let deadline = Date().addingTimeInterval(10)
var samples: [(Double, CGRect)] = []
var last: CGRect?
var split = false
while Date() < deadline {
    let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).filter {
        pids.contains($0[kCGWindowOwnerPID as String] as? Int32 ?? -1) && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0
    }
    if windows.count > 1 { split = true }
    if let bounds = windows.first?[kCGWindowBounds as String] as? NSDictionary,
       let rect = CGRect(dictionaryRepresentation: bounds), rect != last {
        samples.append((Date().timeIntervalSince1970, rect))
        last = rect
    }
    Thread.sleep(forTimeInterval: 0.008)
}
let heights = samples.map { $0.1.height }
let upper = heights.max() ?? 0
let intermediate = heights.filter { $0 > screen.safeAreaInsets.top + 1 && $0 < upper - 1 }.count
for (timestamp, rect) in samples {
    print(String(format: "%.3f", timestamp - (samples.first?.0 ?? timestamp)), NSStringFromRect(rect))
}
guard !split, intermediate >= 2, samples.allSatisfy({ abs($0.1.minY - top) < 1 }) else {
    fputs("FAIL: expected intermediate frames in one continuous top-anchored window; expand/collapse during sampling\n", stderr)
    exit(1)
}
print("PASS: \(intermediate) intermediate window frames; one panel; constant top anchor")
