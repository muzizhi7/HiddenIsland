import AppKit
import Foundation
import IslandCore

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("island-integration-\(UUID().uuidString)")
let suite = "local.hiddenisland.tests.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defaults.set(false, forKey: "showMusic")
defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
let model = AppModel(defaults: defaults, directory: root, startServices: false)
var checks = 0
func expect(_ value: @autoclosure () -> Bool, _ label: String) {
    guard value() else { fatalError("FAIL: \(label)") }
    checks += 1
    print("PASS: \(label)")
}

expect(!model.hasActivity, "empty modules do not create compact activity")
model.presentDetail(.files)
expect(model.hasActivity && model.compactSections == [.files], "empty shelf opens without music or tasks")
model.showShelf = false
expect(!model.expanded && !model.availableSections.contains(.files), "disabled shelf hides and collapses")
model.showShelf = true

model.presentDetail(.timer)
model.countdown.start(seconds: 60)
model.showCountdown = false
expect(model.countdown.state.phase == .paused && !model.availableSections.contains(.timer), "disabling countdown pauses it")
model.showCountdown = true
expect(model.countdown.state.phase == .paused, "reenabling countdown does not resume without command")
model.countdown.soundEnabled = true
expect(defaults.bool(forKey: "countdownSoundEnabled"), "sound preference persists")
model.countdown.soundEnabled = false
model.countdown.cancel()

let base = model.now - 10
let events = [
    TaskEvent(appId: "terminal", sessionId: "rounds", kind: "started", timestamp: base, project: "First"),
    TaskEvent(appId: "terminal", sessionId: "rounds", kind: "completed", timestamp: base + 1),
    TaskEvent(appId: "terminal", sessionId: "rounds", kind: "started", timestamp: base + 2, project: "Second"),
    TaskEvent(appId: "terminal", sessionId: "rounds", kind: "completed", timestamp: base + 3)
]
for (index, event) in events.enumerated() {
    try JSONEncoder().encode(event).write(to: root.appendingPathComponent("events/\(index).json"))
}
model.presentDetail(.files)
model.tick()
expect(model.history.entries.count == 2, "one ingestion batch preserves separate session rounds")
expect(model.history.entries.allSatisfy { $0.status == .completed }, "all round completions are recorded")
expect(model.detailSection == .files, "task updates preserve selected page")
model.history.clear()
model.tick()
expect(model.history.entries.isEmpty, "cleared history does not reappear on next model tick")
model.recordHistory = false
let disabledEvent = TaskEvent(appId: "terminal", sessionId: "disabled", kind: "started", timestamp: model.now)
try JSONEncoder().encode(disabledEvent).write(to: root.appendingPathComponent("events/disabled.json"))
model.tick()
expect(model.history.entries.isEmpty, "disabled recording accepts live tasks without history writes")

let sample = root.appendingPathComponent("sample.txt")
try Data("shelf integration".utf8).write(to: sample)
model.shelf.add(urls: [sample])
model.countdown.start(seconds: 1)
model.previewMusic = MediaSnapshot()
model.expanded = false
expect(model.compactSections == [.music, .tasks, .timer], "four active modules use three priority slots")
model.shelfDragActive = true
expect(model.compactSections == [.music, .tasks, .files], "file drag promotes shelf within three slots")
model.shelfDragActive = false
model.presentDetail(.files)
model.countdown.tick(now: model.now + 3)
expect(model.detailSection == .files && model.countdown.state.phase == .finished, "countdown completion preserves current page")
model.ledger.markDisconnected()
model.previewMusic = nil
model.showTasks = false
model.showShelf = false
model.showCountdown = false
model.expanded = false
expect(!model.hasActivity, "disabled modules do not keep island visible")
print("\(checks) integration checks passed")
