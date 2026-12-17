import AppKit
import Foundation

NSApplication.shared.setActivationPolicy(.prohibited)
let root = FileManager.default.temporaryDirectory.appendingPathComponent("island-interaction-\(UUID().uuidString)")
let suite = "local.hiddenisland.interaction.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defaults.set(false, forKey: "showMusic")
let model = AppModel(defaults: defaults, directory: root, startServices: false)
let overlay = OverlayController(model: model)
var failures = 0
var checks = 0

func expect(_ value: @autoclosure () -> Bool, _ label: String) {
    checks += 1
    if value() { print("PASS: \(label)") }
    else { failures += 1; print("FAIL: \(label)") }
}

func finishPendingDrag() {
    RunLoop.main.run(until: Date().addingTimeInterval(0.7))
}

var gesture = FileDragGesture()
expect(!gesture.hasNewExternalDrag(pasteboardChangeCount: 42), "old drag data without a new press is ignored")
gesture.mouseDown(isLocal: true, pasteboardChangeCount: 42)
expect(!gesture.hasNewExternalDrag(pasteboardChangeCount: 42), "a slightly moved tab click cannot start file receiving")
expect(!gesture.hasNewExternalDrag(pasteboardChangeCount: 43), "application-local drags cannot trigger external file receiving")
gesture.mouseDown(isLocal: false, pasteboardChangeCount: 43)
expect(!gesture.hasNewExternalDrag(pasteboardChangeCount: 43), "an external ordinary click cannot reuse the previous file pasteboard")
expect(gesture.hasNewExternalDrag(pasteboardChangeCount: 44), "new external file drag data can activate the receiving area")
gesture.mouseUp()
expect(!gesture.hasNewExternalDrag(pasteboardChangeCount: 44), "a completed gesture cannot activate again")

model.presentDetail(.tasks)
NotificationCenter.default.post(name: .init("IslandFileDragEntered"), object: nil)
expect(model.detailSection == .files && model.shelfDragActive, "incoming file drag temporarily selects files")
model.detailSection = .music
finishPendingDrag()
expect(model.detailSection == .music && model.expanded, "pending drag cancellation must not undo a music tab click")
expect(!model.shelfDragActive, "cancelled drag releases the receiving state")

model.presentDetail(.tasks)
NotificationCenter.default.post(name: .init("IslandFileDragEntered"), object: nil)
finishPendingDrag()
expect(model.detailSection == .tasks && model.expanded, "cancelled drag still restores its previous page without a new selection")

model.presentDetail(.tasks)
NotificationCenter.default.post(name: .init("IslandFileDragEntered"), object: nil)
model.detailSection = .timer
NotificationCenter.default.post(name: .init("IslandFileDropAccepted"), object: nil)
expect(model.detailSection == .timer, "late accepted file data must not replace a newer tab selection")

model.presentDetail(.tasks)
NotificationCenter.default.post(name: .init("IslandFileDragEntered"), object: nil)
model.expanded = false
finishPendingDrag()
expect(!model.expanded, "pending drag cancellation must not reopen a manually collapsed island")

model.expanded = false
NotificationCenter.default.post(name: .init("IslandFileDragEntered"), object: nil)
NotificationCenter.default.post(name: .init("IslandFileDropAccepted"), object: nil)
expect(model.detailSection == .files && model.expanded && !model.shelfDragActive,
       "accepted drop keeps the receiving page when selection is unchanged")

model.expanded = false
overlay.update()
for window in NSApp.windows { window.orderOut(nil) }
try? FileManager.default.removeItem(at: root)
defaults.removePersistentDomain(forName: suite)
print("\(checks) interaction checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
