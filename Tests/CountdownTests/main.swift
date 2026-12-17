import Foundation
@testable import IslandCore

private var failures = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String,
                    file: StaticString = #file, line: UInt = #line) {
    if !condition() {
        failures += 1
        print("FAIL \(file):\(line): \(message)")
    }
}

private func expectEqual<T: Equatable>(_ actual: @autoclosure () -> T, _ expected: T,
                                       _ message: String, file: StaticString = #file,
                                       line: UInt = #line) {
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

private func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

run("running countdown follows elapsed wall time") {
    var state = CountdownState()
    expect(state.start(seconds: 60, now: 100), "valid duration starts")
    expectEqual(state.phase, .running, "phase")
    expectEqual(state.remaining(at: 110), 50, "remaining uses deadline")
    expectEqual(state.fraction(at: 115), 0.75, "fraction is remaining over duration")
}

run("pause and resume exclude paused wall time") {
    var state = CountdownState()
    _ = state.start(seconds: 60, now: 100)
    state.pause(now: 110)
    expectEqual(state.phase, .paused, "paused phase")
    expectEqual(state.remaining(at: 190), 50, "paused time does not flow")
    expect(state.resume(now: 200), "paused timer resumes")
    expectEqual(state.deadline, 250, "resume derives a new absolute deadline")
}

run("expiry emits only one completion signal") {
    var state = CountdownState()
    _ = state.start(seconds: 10, now: 100)
    expect(!state.tick(now: 109), "early tick is quiet")
    expect(state.tick(now: 110), "first expired tick emits")
    expectEqual(state.phase, .finished, "expired phase")
    expectEqual(state.remaining(at: 999), 0, "finished never becomes negative")
    expect(!state.tick(now: 120), "finished timer cannot emit twice")
    expectEqual(state.fraction(at: 120), 0, "finished fraction is finite zero")
}

run("duration and add boundaries are enforced") {
    var state = CountdownState()
    expect(!state.start(seconds: 0, now: 100), "zero is rejected")
    expect(!state.start(seconds: 86_401, now: 100), "over 24 hours is rejected")
    expect(state.start(seconds: 86_340, now: 100), "near maximum starts")
    expect(state.add(seconds: 60, now: 100), "add reaches maximum")
    expectEqual(state.remaining(at: 100), 86_400, "maximum is retained")
    expect(!state.add(seconds: 1, now: 100), "add beyond maximum is rejected")
    state.cancel()
    expectEqual(state, CountdownState(), "cancel resets all countdown data")
}

run("store reload restores running and paused timers") {
    let runningDirectory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: runningDirectory) }
    let first = CountdownStore(directory: runningDirectory)
    expect(first.start(seconds: 60, now: 100), "store starts")
    let runningReload = CountdownStore(directory: runningDirectory, now: 115)
    expectEqual(runningReload.state.remaining(at: 115), 45, "absolute deadline survives reload")

    runningReload.pause(now: 115)
    let pausedReload = CountdownStore(directory: runningDirectory, now: 10_000)
    expectEqual(pausedReload.state.phase, .paused, "paused phase survives reload")
    expectEqual(pausedReload.state.remaining(at: 10_000), 45, "paused remainder survives reload")
}

run("reload immediately finishes a deadline that passed while app was closed") {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = CountdownStore(directory: directory)
    _ = store.start(seconds: 10, now: 100)
    let reload = CountdownStore(directory: directory, now: 111)
    expectEqual(reload.state.phase, .finished, "past deadline restores as finished")
    expectEqual(reload.state.remaining(at: 111), 0, "expired restore is never negative")
    let secondReload = CountdownStore(directory: directory, now: 120)
    expectEqual(secondReload.state.phase, .finished, "finished restore remains stable")
}

run("expired reload stays available for acknowledgement") {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = CountdownStore(directory: directory)
    _ = store.start(seconds: 10, now: 100)
    expect(store.tick(now: 120), "expiry is reported")
    let reload = CountdownStore(directory: directory, now: 120)
    expectEqual(reload.state.phase, .finished, "finished state persists")
    expect(reload.isActive, "finished state keeps its compact affordance")
    reload.acknowledgeCompletion()
    expectEqual(reload.state.phase, .idle, "acknowledgement dismisses completion")
}

run("disabling pauses a running countdown") {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = CountdownStore(directory: directory)
    _ = store.start(seconds: 60, now: 100)
    store.setEnabled(false, now: 115)
    expectEqual(store.state.phase, .paused, "disable pauses instead of discarding")
    expectEqual(store.state.remaining(at: 500), 45, "disabled countdown remains paused")
}

run("invalid duration reports an actionable store error") {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = CountdownStore(directory: directory)
    expect(!store.start(seconds: .infinity, now: 100), "non-finite duration is rejected")
    expect(store.error != nil, "validation failure is visible")
    expectEqual(store.state.phase, .idle, "invalid input does not mutate state")
}

run("corrupt storage is preserved and replaced only by a later command") {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("countdown.json")
    try! Data("not-json".utf8).write(to: file)
    let store = CountdownStore(directory: directory)
    expect(store.error != nil, "corruption is visible")
    expectEqual(try! String(contentsOf: file), "not-json", "original evidence remains untouched on load")
    let evidence = (try! FileManager.default.contentsOfDirectory(atPath: directory.path)).filter { $0.hasPrefix("countdown.corrupt-") }
    expectEqual(evidence.count, 1, "a quarantined evidence copy exists")
    expect(store.start(seconds: 5, now: 10), "a user command can establish new state")
    expectNoThrowDecode(file)
}

func expectNoThrowDecode(_ file: URL, line: UInt = #line) {
    do {
        _ = try JSONDecoder().decode(CountdownState.self, from: Data(contentsOf: file))
    } catch {
        failures += 1
        print("FAIL \(#file):\(line): saved countdown should decode: \(error)")
    }
}

if failures > 0 {
    print("\(failures) countdown test(s) failed")
    exit(1)
}
print("All countdown tests passed")
