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

private func run(_ name: String, _ body: () throws -> Void) {
    let before = failures
    do { try body() } catch {
        failures += 1
        print("FAIL \(name): unexpected error: \(error)")
    }
    print("\(before == failures ? "PASS" : "FAIL") \(name)")
}

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("hidden-island-shelf-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func makeFile(_ name: String, in directory: URL) throws -> URL {
    let url = directory.appendingPathComponent(name)
    try Data(name.utf8).write(to: url)
    return url
}

run("duplicate local paths retain one reference") {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = try makeFile("draft.txt", in: root)
    let store = ShelfStore(directory: root.appendingPathComponent("data"))
    store.add(urls: [source, source.appendingPathComponent("..", isDirectory: true).appendingPathComponent("draft.txt")])
    expectEqual(store.items.count, 1, "standardized duplicate paths should be ignored")
    expectEqual(store.items.first?.name, "draft.txt", "display name is persisted")
}

run("remove clears only the reference") {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = try makeFile("keep-me.txt", in: root)
    let store = ShelfStore(directory: root.appendingPathComponent("data"))
    store.add(urls: [source])
    guard let item = store.items.first else { throw CocoaError(.fileNoSuchFile) }
    store.remove(item)
    expect(store.items.isEmpty, "the item should be removed")
    expect(FileManager.default.fileExists(atPath: source.path), "removing a shelf item must not delete its source")
}

run("references survive reload and resolve to local files and directories") {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let data = root.appendingPathComponent("data")
    let source = try makeFile("persistent.txt", in: root)
    let folder = root.appendingPathComponent("folder", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    ShelfStore(directory: data).add(urls: [source, folder])
    let restored = ShelfStore(directory: data)
    expectEqual(restored.items.count, 2, "both references should reload")
    expect(restored.items.allSatisfy { restored.resolvedURL(for: $0) != nil }, "existing references should resolve")
}

run("missing references remain visible and removable") {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let data = root.appendingPathComponent("data")
    let source = try makeFile("later-missing.txt", in: root)
    let first = ShelfStore(directory: data)
    first.add(urls: [source])
    try FileManager.default.removeItem(at: source)
    let restored = ShelfStore(directory: data)
    expectEqual(restored.items.count, 1, "a missing source should not discard its reference")
    guard let item = restored.items.first else { throw CocoaError(.fileNoSuchFile) }
    expectEqual(restored.resolvedURL(for: item), nil, "missing references cannot be acted on")
    restored.remove(item)
    expect(restored.items.isEmpty, "missing references should remain removable")
}

run("capacity rejects the twenty-first item") {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ShelfStore(directory: root.appendingPathComponent("data"))
    let sources = try (0..<21).map { try makeFile("\($0).txt", in: root) }
    store.add(urls: sources)
    expectEqual(store.items.count, 20, "the shelf is bounded at twenty references")
    expect(store.error?.contains("20") == true, "capacity rejection should be visible")
}

run("remote and nonexistent additions are rejected without blocking valid files") {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let valid = try makeFile("valid.txt", in: root)
    let store = ShelfStore(directory: root.appendingPathComponent("data"))
    store.add(urls: [URL(string: "https://example.com/file.txt")!, root.appendingPathComponent("absent.txt"), valid])
    expectEqual(store.items.count, 1, "valid files in a partial add should still be retained")
    expect(store.error?.contains("仅支持本地") == true, "remote rejection should be explained")
    expect(store.error?.contains("不存在") == true, "missing-file rejection should be explained")
}

run("corrupt storage is quarantined without being overwritten") {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let data = root.appendingPathComponent("data", isDirectory: true)
    try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
    let original = Data("not valid json".utf8)
    try original.write(to: data.appendingPathComponent("shelf.json"))
    let store = ShelfStore(directory: data)
    expect(store.items.isEmpty, "corrupt storage should not create references")
    expect(store.error?.contains("损坏") == true, "corruption should be visible")
    let evidence = try FileManager.default.contentsOfDirectory(at: data, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix("shelf.corrupt-") }
    expectEqual(evidence.count, 1, "one quarantine copy should preserve the evidence")
    let quarantined = try Data(contentsOf: evidence[0])
    expectEqual(quarantined, original, "quarantine content should remain exact")
    expect(!FileManager.default.fileExists(atPath: data.appendingPathComponent("shelf.json").path), "corrupt primary should not be silently overwritten")
}

run("duplicate persisted UUIDs are quarantined instead of crashing") {
    struct StoredReferenceFixture: Codable { let item: ShelfItem; let bookmark: Data }
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let data = root.appendingPathComponent("data", isDirectory: true)
    try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
    let source = try makeFile("duplicate-id.txt", in: root)
    let bookmark = try source.bookmarkData(options: .withSecurityScope,
                                           includingResourceValuesForKeys: nil, relativeTo: nil)
    let id = UUID()
    let first = ShelfItem(id: id, name: "first", url: source, addedAt: Date(timeIntervalSince1970: 1))
    let second = ShelfItem(id: id, name: "second", url: source, addedAt: Date(timeIntervalSince1970: 2))
    let encoded = try JSONEncoder().encode([
        StoredReferenceFixture(item: first, bookmark: bookmark),
        StoredReferenceFixture(item: second, bookmark: bookmark)
    ])
    try encoded.write(to: data.appendingPathComponent("shelf.json"))
    let store = ShelfStore(directory: data)
    expect(store.items.isEmpty, "duplicate persisted identifiers should reject the whole document")
    expect(store.error?.contains("损坏") == true, "duplicate identifiers should report corrupt storage")
    let evidence = try FileManager.default.contentsOfDirectory(at: data, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix("shelf.corrupt-") }
    expectEqual(evidence.count, 1, "duplicate-ID JSON should be preserved as evidence")
}

run("remove and clear roll back when persistence fails") {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let data = root.appendingPathComponent("data", isDirectory: true)
    let firstURL = try makeFile("first.txt", in: root)
    let secondURL = try makeFile("second.txt", in: root)
    let store = ShelfStore(directory: data)
    store.add(urls: [firstURL, secondURL])
    let originalItems = store.items
    try FileManager.default.removeItem(at: data)
    try Data("blocks directory creation".utf8).write(to: data)

    store.remove(originalItems[0])
    expectEqual(store.items, originalItems, "failed remove persistence should preserve published references")
    expect(store.error?.contains("无法保存") == true, "failed remove should expose persistence failure")
    store.clear()
    expectEqual(store.items, originalItems, "failed clear persistence should preserve published references")
}

run("drop batches retain invalid URLs and describe failed decoding") {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let valid = try makeFile("drop.txt", in: root)
    let remote = URL(string: "https://example.com/drop.txt")!
    let batch = ShelfDropBatch(urls: [remote, valid], failedDecodes: 2)
    expectEqual(batch.urls, [remote, valid], "all decoded URLs should reach ShelfStore validation")
    expect(batch.hasAcceptedLocalURL, "an existing local URL marks the drop as accepted")
    expect(batch.decodingError?.contains("2") == true, "failed provider decoding should be visible")

    let invalid = ShelfDropBatch(urls: [remote], failedDecodes: 1)
    expect(!invalid.hasAcceptedLocalURL, "remote-only drops should not publish acceptance")
    expect(invalid.decodingError != nil, "all-invalid drops should retain a readable failure")
}

if failures > 0 {
    print("\(failures) shelf assertion(s) failed")
    exit(1)
}
print("All shelf tests passed")
