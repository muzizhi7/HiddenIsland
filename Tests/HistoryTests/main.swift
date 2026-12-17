import Foundation
import IslandCore

private var failures = 0
private func expect(_ value: @autoclosure () -> Bool, _ message: String,
                    file: StaticString = #file, line: UInt = #line) {
    if !value() { failures += 1; print("FAIL \(file):\(line): \(message)") }
}
private func equal<T: Equatable>(_ actual: @autoclosure () -> T, _ expected: T,
                                 _ message: String, file: StaticString = #file, line: UInt = #line) {
    let value = actual()
    if value != expected { failures += 1; print("FAIL \(file):\(line): \(message): \(value) != \(expected)") }
}
private func run(_ name: String, _ body: () -> Void) {
    let before = failures; body(); print("\(before == failures ? "PASS" : "FAIL") \(name)")
}
private func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
private func task(id: String = "task", status: TaskStatus = .running, started: Double = 100,
                  updated: Double = 100, demo: Bool = false) -> TaskRecord {
    TaskRecord(id: id, appId: "codex", sessionId: "session", turnId: nil, project: "Project",
               status: status, phase: "thinking", startedAt: started, updatedAt: updated,
               progress: nil, isDemo: demo, workingDirectory: "/tmp/project", resultPaths: ["/tmp/result.txt"])
}

private func historyFile(in directory: URL) -> URL {
    directory.appendingPathComponent("history.json")
}

private func writeSnapshot(entries: [TaskRecord], tombstones: [String: Double] = [:], to directory: URL) {
    let encoder = JSONEncoder()
    let entryData = try! entries.map { try JSONSerialization.jsonObject(with: encoder.encode($0)) }
    let object: [String: Any] = ["entries": entryData, "tombstones": tombstones]
    try! JSONSerialization.data(withJSONObject: object).write(to: historyFile(in: directory))
}

run("old and new event JSON remain Codable") {
    let old = Data(#"{"schemaVersion":1,"eventId":"e","appId":"codex","sessionId":"s","kind":"started","phase":"thinking","timestamp":10,"project":"P"}"#.utf8)
    let decoded = try! JSONDecoder().decode(TaskEvent.self, from: old)
    equal(decoded.workingDirectory, nil, "old event has no cwd")
    equal(decoded.resultPaths, nil, "old event has no results")
    let event = TaskEvent(appId: "codex", sessionId: "s", kind: "started", timestamp: 10,
                          workingDirectory: "/tmp/p", resultPaths: ["/tmp/a"])
    let roundTrip = try! JSONDecoder().decode(TaskEvent.self, from: JSONEncoder().encode(event))
    equal(roundTrip.workingDirectory, "/tmp/p", "cwd round trips")
    equal(roundTrip.resultPaths, ["/tmp/a"], "results round trip")
    let oldRecord = Data(#"{"id":"r","appId":"codex","sessionId":"s","project":"P","status":"completed","phase":"finished","startedAt":10,"updatedAt":11,"isDemo":false}"#.utf8)
    let record = try! JSONDecoder().decode(TaskRecord.self, from: oldRecord)
    equal(record.workingDirectory, nil, "old record has no cwd")
    equal(record.resultPaths, nil, "old record has no results")
}

run("ledger normalizes bounded local paths and preserves same-run metadata") {
    var ledger = TaskLedger()
    ledger.ingest(TaskEvent(appId: "codex", sessionId: "s", kind: "started", timestamp: 10,
                            workingDirectory: "/tmp/a/../project", resultPaths: ["/tmp/x/../one", "/tmp/one", "relative", "https://x/y"]))
    equal(ledger.tasks.first?.workingDirectory, "/tmp/project", "cwd standardized")
    equal(ledger.tasks.first?.resultPaths, ["/tmp/one"], "results validated and deduplicated")
    ledger.ingest(TaskEvent(appId: "codex", sessionId: "s", kind: "activity", timestamp: 11))
    equal(ledger.tasks.first?.resultPaths, ["/tmp/one"], "absent same-run metadata is retained")
    ledger.ingest(TaskEvent(appId: "codex", sessionId: "s", kind: "completed", timestamp: 12))
    ledger.ingest(TaskEvent(appId: "codex", sessionId: "s", kind: "started", timestamp: 20))
    equal(ledger.tasks.first?.workingDirectory, nil, "new session-only round clears old cwd")
    equal(ledger.tasks.first?.resultPaths, nil, "new session-only round clears old artifacts")
    equal(ledger.tasks.first?.startedAt, 20, "new round receives a new history identity")
}

run("load rejects duplicate identities without crashing") {
    let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
    writeSnapshot(entries: [task(status: .completed), task(status: .failed)], to: directory)
    let store = TaskHistoryStore(directory: directory, now: 200)
    expect(store.error != nil, "duplicate identity is reported")
    expect(store.entries.isEmpty, "ambiguous snapshot is not loaded")
    let evidence = try! FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    expect(evidence.contains { $0.lastPathComponent.hasPrefix("history.corrupt-") }, "duplicate snapshot is quarantined")
}

run("load validates and trims persisted history at injected time") {
    let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
    let now = 1_000_000.0
    var records = (0..<105).map { task(id: "t\($0)", status: .completed, started: now - Double($0), updated: now - Double($0)) }
    records.append(task(id: "old", status: .completed, started: now - 604_801, updated: now - 604_801))
    writeSnapshot(entries: records, to: directory)
    let store = TaskHistoryStore(directory: directory, now: now)
    equal(store.entries.count, 100, "load enforces capacity without recording")
    expect(!store.entries.contains { $0.id == "old" }, "load removes expired rows")
    let persisted = try! JSONSerialization.jsonObject(with: Data(contentsOf: historyFile(in: directory))) as! [String: Any]
    equal((persisted["entries"] as? [Any])?.count, 100, "normalized load is persisted")
}

run("load quarantines unsafe persisted fields") {
    let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
    writeSnapshot(entries: [task(id: "", status: .completed, started: 100, updated: 2_000_000)], to: directory)
    let store = TaskHistoryStore(directory: directory, now: 1_000_000)
    expect(store.error != nil, "invalid row is reported")
    expect(store.entries.isEmpty, "future and empty-id row is rejected")
}

run("history separates rounds, ignores demos and stale snapshots") {
    let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
    let store = TaskHistoryStore(directory: directory)
    store.record([task(status: .completed, started: 100, updated: 110)], now: 110)
    store.record([task(status: .running, started: 200, updated: 200)], now: 200)
    store.record([task(status: .failed, started: 100, updated: 105)], now: 200)
    store.record([task(id: "demo", updated: 201, demo: true)], now: 201)
    equal(store.entries.count, 2, "two real rounds retained")
    equal(store.entries.first { $0.startedAt == 100 }?.status, .completed, "stale update refused")
}

run("history keeps seven days and latest one hundred") {
    let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
    let store = TaskHistoryStore(directory: directory)
    let now = 1_000_000.0
    var records = (0..<105).map { task(id: "t\($0)", status: .completed, started: now + Double($0), updated: now + Double($0)) }
    records.append(task(id: "old", status: .completed, started: now - 604_801, updated: now - 604_801))
    store.record(records, now: now + 200)
    equal(store.entries.count, 100, "capacity applied after age trimming")
    equal(store.entries.first?.id, "t104", "newest entry sorts first")
    expect(!store.entries.contains { $0.id == "old" }, "expired record removed")
}

run("restart changes active history to unknown") {
    let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
    TaskHistoryStore(directory: directory).record([task(status: .waiting)], now: 100)
    let restored = TaskHistoryStore(directory: directory, now: 100)
    equal(restored.entries.first?.status, .unknown, "active persisted status is not restored as live")
    equal(restored.entries.first?.phase, "unknown", "restored active phase is unknown")
}

run("equal timestamp accepts real changes but not stale active restoration") {
    let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
    let store = TaskHistoryStore(directory: directory, now: 100)
    store.record([task(status: .running)], now: 100)
    store.record([task(status: .unknown)], now: 100)
    equal(store.entries.first?.status, .unknown, "equal-stamp disconnect state is recorded")

    let restored = TaskHistoryStore(directory: directory, now: 100)
    restored.record([task(status: .running)], now: 100)
    equal(restored.entries.first?.status, .unknown, "old active snapshot cannot overwrite restored unknown")
    restored.record([task(status: .completed)], now: 100)
    equal(restored.entries.first?.status, .completed, "equal-stamp terminal transition is recorded")
}

run("trimmed input does not rewrite an unchanged snapshot") {
    let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
    let store = TaskHistoryStore(directory: directory, now: 1_000_000)
    let current = task(status: .completed, started: 999_999, updated: 999_999)
    let old = task(id: "old", status: .completed, started: 1, updated: 1)
    store.record([current], now: 1_000_000)
    let before = try! historyFile(in: directory).resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
    store.record([current, old], now: 1_000_000)
    let after = try! historyFile(in: directory).resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
    equal(String(describing: after), String(describing: before), "unchanged final snapshot keeps the same file")
}

run("clear and remove suppress unchanged snapshots but allow later updates") {
    let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
    let store = TaskHistoryStore(directory: directory)
    let original = task(status: .completed, updated: 110)
    store.record([original], now: 110); store.remove(original); store.record([original], now: 110)
    expect(store.entries.isEmpty, "removed unchanged row stays removed")
    store.record([task(status: .completed, updated: 111)], now: 111)
    equal(store.entries.count, 1, "later update can reappear")
    store.clear(); store.record([task(status: .completed, updated: 111)], now: 111)
    expect(store.entries.isEmpty, "cleared unchanged row stays cleared")
    store.record([task(status: .completed, updated: 112)], now: 112)
    equal(store.entries.count, 1, "later update after clear can reappear")
}

run("remove and clear roll back when persistence fails") {
    for operation in ["remove", "clear"] {
        let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = TaskHistoryStore(directory: directory, now: 110)
        let original = task(status: .completed, updated: 110)
        store.record([original], now: 110)
        try! FileManager.default.removeItem(at: directory)
        try! Data("not a directory".utf8).write(to: directory)
        if operation == "remove" { store.remove(original) } else { store.clear() }
        equal(store.entries.count, 1, "\(operation) keeps memory consistent after save failure")
        expect(store.error != nil, "\(operation) exposes save failure")
    }
}

run("corrupt history is preserved and reported") {
    let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
    try! Data("broken".utf8).write(to: directory.appendingPathComponent("history.json"))
    let store = TaskHistoryStore(directory: directory)
    expect(store.error != nil, "initial load error is visible")
    expect(store.entries.isEmpty, "corrupt content is not interpreted")
    let evidence = (try! FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))
    expect(evidence.contains { $0.lastPathComponent.hasPrefix("history.corrupt-") }, "corrupt evidence retained")
}

print("13 history checks, \(failures) failed assertions")
exit(failures == 0 ? 0 : 1)
