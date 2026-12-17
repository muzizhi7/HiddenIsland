import AppKit
import Foundation

NSApplication.shared.setActivationPolicy(.prohibited)
let tracker = AuxiliaryInteractionTracker()
var checks = 0
func expect(_ condition: @autoclosure () -> Bool, _ label: String) {
    guard condition() else { fatalError("FAIL: \(label)") }
    checks += 1
    print("PASS: \(label)")
}
func window() -> NSWindow {
    let result = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 80, height: 80), styleMask: .borderless, backing: .buffered, defer: false)
    result.isReleasedWhenClosed = false
    result.orderFront(nil)
    return result
}

let preview = window()
var releases = 0
let previewToken = tracker.begin { releases += 1 }
tracker.attach(previewToken, to: preview)
expect(tracker.isActive, "visible preview protects island interaction")
preview.orderOut(nil)
expect(!tracker.isActive, "hidden preview releases protection without a close callback")
expect(releases == 1, "hidden preview releases resources once")
tracker.end(previewToken)
expect(releases == 1, "late close callback does not release twice")

let chooser = window()
let chooserToken = tracker.begin()
tracker.attach(chooserToken, to: chooser)
let shareToken = tracker.begin()
chooser.orderOut(nil)
expect(tracker.isActive, "closing one auxiliary preserves another open interaction")
tracker.end(shareToken)
expect(!tracker.isActive, "last auxiliary completion restores outside clicks")

let coveredPreview = window()
let coveredToken = tracker.begin()
tracker.attach(coveredToken, to: coveredPreview)
coveredPreview.resignKey()
expect(tracker.isActive, "a visible non-key preview retains protection")
coveredPreview.orderOut(nil)
RunLoop.main.run(until: Date().addingTimeInterval(0.25))
expect(!tracker.isActive, "visibility watcher releases protection after order-out")
print("\(checks) auxiliary checks passed")
