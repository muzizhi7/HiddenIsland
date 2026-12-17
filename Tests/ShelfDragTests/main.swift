import AppKit
import Foundation

private var failures = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String,
                    file: StaticString = #file, line: UInt = #line) {
    if !condition() {
        failures += 1
        print("FAIL \(file):\(line): \(message)")
    }
}

private func expectEqual<T: Equatable>(_ actual: @autoclosure () -> T,
                                       _ expected: T, _ message: String,
                                       file: StaticString = #file, line: UInt = #line) {
    let value = actual()
    if value != expected {
        failures += 1
        print("FAIL \(file):\(line): \(message): \(value) != \(expected)")
    }
}

private func run(_ name: String, _ body: () -> Void) {
    let before = failures
    body()
    print("\(before == failures ? "PASS" : "FAIL") \(name)")
}

run("external copy accepts once and balances security scope") {
    var accepted = 0
    var starts = 0
    var stops = 0
    var interactionStarts = 0
    var interactionEnds = 0
    let url = URL(fileURLWithPath: "/tmp/original.txt")
    let lifecycle = ShelfDragLifecycle(
        url: url,
        onAccepted: { accepted += 1 },
        startAccessing: { starts += 1; return true },
        stopAccessing: { stops += 1 },
        beginInteraction: { interactionStarts += 1 },
        endInteraction: { interactionEnds += 1 }
    )

    lifecycle.finish(operation: .copy)
    lifecycle.finish(operation: .copy)

    expectEqual(accepted, 1, "a successful drag must remove one reference exactly once")
    expectEqual(starts, 1, "scope should begin once per drag")
    expectEqual(stops, 1, "scope should close once even if AppKit repeats completion")
    expectEqual(interactionStarts, 1, "one interaction guard should cover the drag")
    expectEqual(interactionEnds, 1, "the interaction guard should end exactly once")
    expectEqual(lifecycle.url, url, "the drag lifecycle retains its original URL")
}

run("a transferred interaction is released without being started twice") {
    let interaction = AuxiliaryInteractionTracker.shared.begin()
    expect(AuxiliaryInteractionTracker.shared.isActive, "mouseDown should guard the outgoing gesture")
    let lifecycle = ShelfDragLifecycle(
        url: URL(fileURLWithPath: "/tmp/transferred.txt"),
        onAccepted: {},
        startAccessing: { false },
        stopAccessing: {},
        beginInteraction: {},
        endInteraction: { AuxiliaryInteractionTracker.shared.end(interaction) }
    )
    lifecycle.finish(operation: NSDragOperation(rawValue: 0))
    lifecycle.finish(operation: .copy)

    expect(!AuxiliaryInteractionTracker.shared.isActive,
           "the session must release the mouseDown token after any drag result")
}

run("successful copy never changes the source file") {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("hidden-island-drag-\(UUID().uuidString)", isDirectory: true)
    let url = directory.appendingPathComponent("source.txt")
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try? Data("keep".utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: directory) }

    var removedReference = false
    let lifecycle = ShelfDragLifecycle(
        url: url,
        onAccepted: { removedReference = true },
        startAccessing: { false },
        stopAccessing: {}
    )
    lifecycle.finish(operation: .copy)

    expect(removedReference, "the owner receives the accepted-copy callback")
    expect(FileManager.default.fileExists(atPath: url.path), "the source file must remain in place")
    expectEqual(try? String(contentsOf: url), "keep", "the source contents must remain unchanged")
}

run("cancelled and failed drags retain the reference") {
    for operation in [NSDragOperation(rawValue: 0), .move, .delete, .generic] {
        var accepted = 0
        var stops = 0
        let lifecycle = ShelfDragLifecycle(
            url: URL(fileURLWithPath: "/tmp/keep.txt"),
            onAccepted: { accepted += 1 },
            startAccessing: { true },
            stopAccessing: { stops += 1 }
        )
        lifecycle.finish(operation: operation)
        expectEqual(accepted, 0, "operation \(operation) must retain the reference")
        expectEqual(stops, 1, "operation \(operation) must release its scope")
    }
}

run("link is accepted only when it was offered") {
    var accepted = 0
    let notOffered = ShelfDragLifecycle(
        url: URL(fileURLWithPath: "/tmp/link.txt"),
        offeredOperations: [.copy],
        onAccepted: { accepted += 1 },
        startAccessing: { false },
        stopAccessing: {}
    )
    notOffered.finish(operation: .link)
    expectEqual(accepted, 0, "an unoffered link result is not a successful source operation")

    let offered = ShelfDragLifecycle(
        url: URL(fileURLWithPath: "/tmp/link.txt"),
        offeredOperations: [.copy, .link],
        onAccepted: { accepted += 1 },
        startAccessing: { false },
        stopAccessing: {}
    )
    offered.finish(operation: .link)
    expectEqual(accepted, 1, "an explicitly offered link result is accepted")
}

run("application-local destinations are rejected at the source") {
    let localMask = ShelfDragPolicy.operationMask(for: .withinApplication)
    expectEqual(localMask, [],
                "the shelf must not accept dragging back into its own application")
    expectEqual(ShelfDragPolicy.operationMask(for: .outsideApplication), [.copy],
                "external destinations receive copy semantics only")

    var accepted = 0
    let lifecycle = ShelfDragLifecycle(
        url: URL(fileURLWithPath: "/tmp/local.txt"),
        onAccepted: { accepted += 1 },
        startAccessing: { false },
        stopAccessing: {}
    )
    lifecycle.finish(operation: localMask)
    expectEqual(accepted, 0, "a same-application drop cannot invoke the acceptance callback")
}

run("an active drag keeps the original callback when the represented view updates") {
    var removed: [String] = []
    let original = ShelfDragLifecycle(
        url: URL(fileURLWithPath: "/tmp/first.txt"),
        onAccepted: { removed.append("first") },
        startAccessing: { false },
        stopAccessing: {}
    )

    // This models SwiftUI updating the reusable source view while AppKit still owns the old session.
    let replacement = ShelfDragLifecycle(
        url: URL(fileURLWithPath: "/tmp/second.txt"),
        onAccepted: { removed.append("second") },
        startAccessing: { false },
        stopAccessing: {}
    )
    original.finish(operation: .copy)

    expectEqual(removed, ["first"], "completion must target the item captured at drag start")
    expectEqual(replacement.url.lastPathComponent, "second.txt", "the later item remains independent")
}

if failures > 0 {
    print("\(failures) shelf drag assertion(s) failed")
    exit(1)
}
print("All shelf drag tests passed")
