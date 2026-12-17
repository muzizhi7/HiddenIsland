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

private func expectEqual<T: Equatable>(_ actual: @autoclosure () -> T,
                                       _ expected: T, _ message: String,
                                       file: StaticString = #file, line: UInt = #line) {
    let value = actual()
    if value != expected {
        failures += 1
        print("FAIL \(file):\(line): \(message): \(value) != \(expected)")
    }
}

private func line(_ value: String) -> Data { Data(value.utf8) }

private func run(_ name: String, _ body: () -> Void) {
    let before = failures
    body()
    print("\(before == failures ? "PASS" : "FAIL") \(name)")
}

run("full messages replace all prior media fields") {
    var state = MediaStateReducer()
    let first = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","playing":true,"title":"First","artist":"Artist","album":"Album","durationMicros":120000000,"elapsedTimeMicros":30000000,"timestampEpochMicros":10000000,"playbackRate":1,"prohibitsSkip":false,"artworkData":"AQID","uniqueIdentifier":"track-1"}}"#
    expect(state.consume(line(first), receivedAt: 40), "full message should parse")
    expectEqual(state.snapshot?.bundleID, "com.apple.Music", "source")
    expectEqual(state.snapshot?.duration, 120, "duration converts from microseconds")
    expectEqual(state.snapshot?.elapsed, 30, "elapsed converts from microseconds")
    expectEqual(state.snapshot?.observedAt, 10, "timestamp converts from microseconds")
    expectEqual(state.snapshot?.artwork, Data([1, 2, 3]), "artwork decodes")
    expectEqual(state.snapshot?.canSkipNext, true, "explicitly permitted skips are enabled")

    let replacement = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","playing":false,"title":"Second"}}"#
    expect(state.consume(line(replacement), receivedAt: 50), "replacement should parse")
    expectEqual(state.snapshot?.title, "Second", "new title")
    expectEqual(state.snapshot?.artist, "", "absent replacement artist is cleared")
    expectEqual(state.snapshot?.artwork, nil, "absent replacement artwork is cleared")
    expectEqual(state.snapshot?.observedAt, 50, "a stopped snapshot is stamped when received")
}

run("diff messages distinguish absent fields from null fields") {
    var state = MediaStateReducer()
    let full = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.spotify.client","playing":true,"title":"Song","artist":"Singer","album":"Record","artworkData":"BAUG","uniqueIdentifier":"stable"}}"#
    expect(state.consume(line(full), receivedAt: 10), "baseline should parse")
    let diff = #"{"type":"data","diff":true,"payload":{"artist":null}}"#
    expect(state.consume(line(diff), receivedAt: 11), "diff should parse")
    expectEqual(state.snapshot?.artist, "", "explicit null clears a field")
    expectEqual(state.snapshot?.album, "Record", "absent diff field is retained")
    expectEqual(state.snapshot?.artwork, Data([4, 5, 6]), "same-track artwork is retained")
}

run("source or track changes cannot reuse stale artwork") {
    var sourceState = MediaStateReducer()
    let sourceFull = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","playing":true,"title":"Song","artworkData":"AQI="}}"#
    expect(sourceState.consume(line(sourceFull), receivedAt: 10), "source baseline")
    let sourceDiff = #"{"type":"data","diff":true,"payload":{"bundleIdentifier":"com.spotify.client"}}"#
    expect(sourceState.consume(line(sourceDiff), receivedAt: 11), "source diff")
    expectEqual(sourceState.snapshot?.artwork, nil, "source change clears old artwork")

    var trackState = MediaStateReducer()
    expect(trackState.consume(line(sourceFull), receivedAt: 10), "track baseline")
    let trackDiff = #"{"type":"data","diff":true,"payload":{"title":"Another Song"}}"#
    expect(trackState.consume(line(trackDiff), receivedAt: 11), "track diff")
    expectEqual(trackState.snapshot?.artwork, nil, "track change clears old artwork")
}

run("source changes cannot reuse prior provider metadata") {
    var state = MediaStateReducer()
    let full = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","playing":true,"title":"Old Song","artist":"Old Artist","durationMicros":90000000,"artworkData":"AQI="}}"#
    expect(state.consume(line(full), receivedAt: 10), "source baseline")
    let sourceOnly = #"{"type":"data","diff":true,"payload":{"bundleIdentifier":"com.spotify.client"}}"#
    expect(state.consume(line(sourceOnly), receivedAt: 11), "source-only diff")
    expectEqual(state.snapshot, nil, "partial new source does not inherit an old track")
    let metadata = #"{"type":"data","diff":true,"payload":{"playing":true,"title":"New Song"}}"#
    expect(state.consume(line(metadata), receivedAt: 12), "new source metadata")
    expectEqual(state.snapshot?.bundleID, "com.spotify.client", "new source is retained")
    expectEqual(state.snapshot?.artist, "", "old artist is not retained")
    expectEqual(state.snapshot?.duration, nil, "old duration is not retained")
    expectEqual(state.snapshot?.artwork, nil, "old artwork is not retained")
}

run("track identity changes clear the prior metadata and timeline") {
    var state = MediaStateReducer()
    let full = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","playing":true,"title":"Old Song","artist":"Old Artist","durationMicros":90000000,"elapsedTimeMicros":45000000,"uniqueIdentifier":"old"}}"#
    expect(state.consume(line(full), receivedAt: 10), "track baseline")
    let identity = #"{"type":"data","diff":true,"payload":{"uniqueIdentifier":"new"}}"#
    expect(state.consume(line(identity), receivedAt: 11), "identity diff")
    expectEqual(state.snapshot, nil, "new identity cannot retain the old title")
    let title = #"{"type":"data","diff":true,"payload":{"title":"New Song"}}"#
    expect(state.consume(line(title), receivedAt: 12), "new title diff")
    expectEqual(state.snapshot?.title, "New Song", "new track becomes visible")
    expectEqual(state.snapshot?.artist, "", "old artist is cleared")
    expectEqual(state.snapshot?.duration, nil, "old duration is cleared")
    expectEqual(state.snapshot?.elapsed, 0, "old elapsed time is cleared")
}

run("malformed input does not destroy the last valid snapshot") {
    var state = MediaStateReducer()
    let full = #"{"bundleIdentifier":"com.apple.Music","playing":true,"title":"Song"}"#
    expect(state.consume(line(full), receivedAt: 10), "raw get response should parse")
    expect(!state.consume(line("not-json"), receivedAt: 11), "invalid JSON should be rejected")
    expect(!state.consume(line(#"{"type":"unknown","payload":{}}"#), receivedAt: 12), "unknown envelope should be rejected")
    expectEqual(state.snapshot?.title, "Song", "malformed messages preserve valid state")
}

run("playback position pauses and clamps to duration") {
    let playing = MediaSnapshot(bundleID: "player", title: "Song", isPlaying: true,
                                duration: 100, elapsed: 98, observedAt: 10, rate: 1)
    expectEqual(playing.position(at: 15), 100, "position clamps at duration")
    expectEqual(playing.position(at: 5), 98, "a future observation never rewinds playback")
    let paused = MediaSnapshot(bundleID: "player", title: "Song", isPlaying: false,
                               duration: 100, elapsed: 48, observedAt: 10, rate: 1)
    expectEqual(paused.position(at: 50), 48, "paused playback stays fixed")
}

run("reset and null messages clear media without accepting orphan diffs") {
    var state = MediaStateReducer()
    let full = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","playing":true,"title":"Song"}}"#
    expect(state.consume(line(full), receivedAt: 10), "baseline")
    state.reset()
    expectEqual(state.snapshot, nil, "reset clears snapshot")
    let orphan = #"{"type":"data","diff":true,"payload":{"artist":"Orphan"}}"#
    expect(state.consume(line(orphan), receivedAt: 11), "orphan diff is valid but inert")
    expectEqual(state.snapshot, nil, "orphan diff cannot invent partial media")
    expect(state.consume(line("null"), receivedAt: 12), "null is a valid clear message")
    expectEqual(state.snapshot, nil, "null keeps media cleared")
}

run("commands require the same source and an advertised capability") {
    let media = MediaSnapshot(bundleID: "com.apple.Music", title: "Song", isPlaying: true,
                              duration: 100, canPlayPause: true, canSkipNext: true,
                              canSkipPrevious: false, canSeek: true)
    expect(media.allows(.playPause, expectedBundleID: "com.apple.Music"), "matching source may play/pause")
    expect(!media.allows(.playPause, expectedBundleID: "com.spotify.client"), "mismatched source is rejected")
    expect(!media.allows(.previous, expectedBundleID: "com.apple.Music"), "unsupported previous is rejected")
    expect(media.allows(.seek(50), expectedBundleID: "com.apple.Music"), "finite in-range seek is accepted")
    expect(!media.allows(.seek(.infinity), expectedBundleID: "com.apple.Music"), "non-finite seek is rejected")
    expect(!media.allows(.seek(101), expectedBundleID: "com.apple.Music"), "seek beyond duration is rejected")
    let sameTrack = MediaSnapshot(bundleID: "com.apple.Music", title: "Song", isPlaying: true,
                                  duration: 100)
    let nextTrack = MediaSnapshot(bundleID: "com.apple.Music", title: "Next Song", isPlaying: true,
                                  duration: 100)
    expect(media.hasSameTrack(as: sameTrack), "same-source seek recognizes the displayed track")
    expect(!media.hasSameTrack(as: nextTrack), "same-source auto-advance invalidates an old seek")
}

run("known players expose skip unless the source explicitly prohibits it") {
    var state = MediaStateReducer()
    let appleMusic = #"{"bundleIdentifier":"com.apple.Music","playing":true,"title":"Song"}"#
    expect(state.consume(line(appleMusic), receivedAt: 10), "Apple Music response")
    expectEqual(state.snapshot?.canSkipNext, true, "known Apple Music source can skip")
    let prohibited = #"{"bundleIdentifier":"com.apple.Music","playing":true,"title":"Song","prohibitsSkip":true}"#
    expect(state.consume(line(prohibited), receivedAt: 11), "prohibited response")
    expectEqual(state.snapshot?.canSkipNext, false, "explicit prohibition wins")
    let unknown = #"{"bundleIdentifier":"example.unknown","playing":true,"title":"Song"}"#
    expect(state.consume(line(unknown), receivedAt: 12), "unknown response")
    expectEqual(state.snapshot?.canSkipNext, false, "unknown source is not assumed capable")
}

run("stopping playback uses receipt time when no timestamp changed") {
    var state = MediaStateReducer()
    let full = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","playing":true,"title":"Song","elapsedTimeMicros":12000000,"timestampEpochMicros":10000000,"playbackRate":1}}"#
    expect(state.consume(line(full), receivedAt: 20), "playing baseline")
    let stopped = #"{"type":"data","diff":true,"payload":{"playing":false,"playbackRate":0}}"#
    expect(state.consume(line(stopped), receivedAt: 25), "stop diff")
    expectEqual(state.snapshot?.observedAt, 25, "stop is stamped at receipt")
    expectEqual(state.snapshot?.position(at: 50), 27, "stop freezes the projected transition position")
}

run("transient null elapsed does not jump an unchanged track to zero") {
    var state = MediaStateReducer()
    let full = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","playing":true,"title":"Song","elapsedTimeMicros":100000000,"timestampEpochMicros":100000000,"playbackRate":1,"uniqueIdentifier":"track"}}"#
    expect(state.consume(line(full), receivedAt: 105), "playing baseline")
    let stopped = #"{"type":"data","diff":true,"payload":{"playing":false,"elapsedTimeMicros":null,"playbackRate":0}}"#
    expect(state.consume(line(stopped), receivedAt: 110), "transient null pause diff")
    expectEqual(state.snapshot?.elapsed, 110, "prior position is projected to the transition")
    expectEqual(state.snapshot?.position(at: 200), 110, "paused progress stays at the projected position")
    let metadata = #"{"type":"data","diff":true,"payload":{"artist":"Updated Artist"}}"#
    expect(state.consume(line(metadata), receivedAt: 111), "metadata-only follow-up")
    expectEqual(state.snapshot?.elapsed, 110, "normalized pause position persists in reducer state")
    expectEqual(state.snapshot?.position(at: 200), 110, "metadata update cannot restore stale progress")
}

run("resuming without a fresh timestamp starts from receipt time") {
    var state = MediaStateReducer()
    let paused = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","playing":false,"title":"Song","elapsedTimeMicros":12000000,"timestampEpochMicros":10000000,"playbackRate":0}}"#
    expect(state.consume(line(paused), receivedAt: 20), "paused baseline")
    let resumed = #"{"type":"data","diff":true,"payload":{"playing":true,"playbackRate":1}}"#
    expect(state.consume(line(resumed), receivedAt: 30), "resume diff")
    expectEqual(state.snapshot?.observedAt, 30, "resume anchors at receipt")
    expectEqual(state.snapshot?.position(at: 31), 13, "resume advances only after receipt")
}

run("fractional ISO timestamps are accepted") {
    var state = MediaStateReducer()
    let full = #"{"bundleIdentifier":"com.apple.Music","playing":true,"title":"Song","timestamp":"1970-01-01T00:00:10.500Z"}"#
    expect(state.consume(line(full), receivedAt: 20), "fractional timestamp response")
    expectEqual(state.snapshot?.observedAt, 10.5, "fractional timestamp")
}

run("stream generations reject late callbacks from replaced processes") {
    var session = MediaStreamSession()
    let old = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"old.player","playing":true,"title":"Old"}}"#
    let new = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"new.player","playing":true,"title":"New"}}"#
    session.begin(generation: 1)
    expect(session.consume(line(old), generation: 1, receivedAt: 10), "first generation baseline")
    session.begin(generation: 2)
    expectEqual(session.snapshot, nil, "new generation starts without stale media")
    expect(!session.consume(line(old), generation: 1, receivedAt: 11), "late old callback is rejected")
    expectEqual(session.snapshot, nil, "late callback cannot contaminate the new generation")
    expect(session.consume(line(new), generation: 2, receivedAt: 12), "active generation update")
    expect(!session.end(generation: 1), "old termination cannot end the active generation")
    expectEqual(session.snapshot?.bundleID, "new.player", "old termination preserves active media")
    expect(session.end(generation: 2), "active generation ends")
    expectEqual(session.snapshot, nil, "ending active stream clears media")
}

run("process cancellation prevents a queued media operation from launching") {
    let registry = MediaMonitor.ProcessRegistry()
    let staleEpoch = registry.captureEpoch()
    registry.cancelAll()
    let cancelled = Process()
    cancelled.executableURL = URL(fileURLWithPath: "/usr/bin/true")
    do {
        let didLaunch = try registry.launch(cancelled, epoch: staleEpoch)
        expect(!didLaunch, "cancelled epoch is rejected")
        expect(!cancelled.isRunning, "rejected operation never launches")
    } catch {
        expect(false, "cancelled launch should not throw: \(error)")
    }

    let currentEpoch = registry.captureEpoch()
    let allowed = Process()
    allowed.executableURL = URL(fileURLWithPath: "/usr/bin/true")
    do {
        let didLaunch = try registry.launch(allowed, epoch: currentEpoch)
        expect(didLaunch, "current epoch launches")
        allowed.waitUntilExit()
        registry.remove(allowed)
        expectEqual(allowed.terminationStatus, 0, "current operation completes")
    } catch {
        expect(false, "current launch should succeed: \(error)")
    }
}

print("16 tests, \(failures) failed assertions")
exit(failures == 0 ? 0 : 1)
