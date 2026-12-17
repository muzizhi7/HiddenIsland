import Foundation
import CoreFoundation

public enum MediaCommand: Equatable {
    case playPause
    case next
    case previous
    case seek(Double)
}

public struct MediaSnapshot: Equatable {
    public var bundleID: String
    public var title: String
    public var artist: String
    public var album: String
    public var artwork: Data?
    public var isPlaying: Bool
    public var duration: Double?
    public var elapsed: Double
    public var observedAt: Double
    public var rate: Double
    public var canPlayPause: Bool
    public var canSkipNext: Bool
    public var canSkipPrevious: Bool
    public var canSeek: Bool

    public init(bundleID: String = "", title: String = "", artist: String = "",
                album: String = "", artwork: Data? = nil, isPlaying: Bool = false,
                duration: Double? = nil, elapsed: Double = 0, observedAt: Double = 0,
                rate: Double = 0, canPlayPause: Bool = false,
                canSkipNext: Bool = false, canSkipPrevious: Bool = false,
                canSeek: Bool = false) {
        self.bundleID = bundleID
        self.title = title
        self.artist = artist
        self.album = album
        self.artwork = artwork
        self.isPlaying = isPlaying
        self.duration = duration
        self.elapsed = elapsed
        self.observedAt = observedAt
        self.rate = rate
        self.canPlayPause = canPlayPause
        self.canSkipNext = canSkipNext
        self.canSkipPrevious = canSkipPrevious
        self.canSeek = canSeek
    }

    public func position(at time: Double) -> Double {
        let base = elapsed.isFinite ? max(0, elapsed) : 0
        let delta = time.isFinite && observedAt.isFinite ? max(0, time - observedAt) : 0
        let speed = rate.isFinite ? max(0, rate) : 0
        let projected = base + (isPlaying ? delta * speed : 0)
        guard let duration = duration, duration.isFinite, duration > 0 else {
            return projected
        }
        return min(duration, projected)
    }

    public func allows(_ command: MediaCommand, expectedBundleID: String) -> Bool {
        guard !bundleID.isEmpty, bundleID == expectedBundleID else { return false }
        switch command {
        case .playPause:
            return canPlayPause
        case .next:
            return canSkipNext
        case .previous:
            return canSkipPrevious
        case .seek(let position):
            guard canSeek, position.isFinite, position >= 0,
                  let duration = duration, duration.isFinite, duration > 0 else { return false }
            return position <= duration
        }
    }

    public func hasSameTrack(as other: MediaSnapshot) -> Bool {
        bundleID == other.bundleID && title == other.title && artist == other.artist &&
            album == other.album && duration == other.duration
    }

}

/// Reduces MediaRemote Adapter `stream` envelopes and raw `get` responses.
public struct MediaStateReducer {
    public private(set) var snapshot: MediaSnapshot?
    private var payload: [String: Any]?

    public init() {}

    public mutating func reset() {
        payload = nil
        snapshot = nil
    }

    @discardableResult
    public mutating func consume(_ data: Data,
                                 receivedAt: Double = Date().timeIntervalSince1970) -> Bool {
        guard !data.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return false
        }
        if object is NSNull {
            reset()
            return true
        }
        guard let dictionary = object as? [String: Any] else { return false }

        let incoming: [String: Any]
        let isDiff: Bool
        if dictionary["type"] != nil || dictionary["payload"] != nil || dictionary["diff"] != nil {
            guard dictionary["type"] as? String == "data",
                  let diff = Self.bool(dictionary["diff"]),
                  let body = dictionary["payload"] as? [String: Any] else { return false }
            incoming = body
            isDiff = diff
        } else {
            incoming = dictionary
            isDiff = false
        }

        if !isDiff && incoming.isEmpty {
            reset()
            return true
        }
        if isDiff && payload == nil {
            return true
        }

        let receipt = receivedAt.isFinite ? receivedAt : Date().timeIntervalSince1970
        let previous = payload
        let previousSnapshot = snapshot
        var merged = isDiff ? (payload ?? [:]) : incoming
        var anchorAtReceipt = false
        var continuityElapsed: Double?
        if isDiff {
            for (key, value) in incoming {
                if value is NSNull { merged.removeValue(forKey: key) }
                else { merged[key] = value }
            }
            if let previous = previous {
                let sourceChanged = Self.sourceID(in: previous) != Self.sourceID(in: merged)
                let trackChanged = Self.trackChanged(from: previous, to: merged)
                if sourceChanged {
                    merged = incoming.reduce(into: [:]) { result, entry in
                        if !(entry.value is NSNull) { result[entry.key] = entry.value }
                    }
                } else if trackChanged {
                    for key in Self.trackScopedKeys where incoming[key] == nil {
                        merged.removeValue(forKey: key)
                    }
                }
                let anchorFieldsChanged = incoming["playing"] != nil ||
                    incoming["elapsedTime"] != nil || incoming["elapsedTimeMicros"] != nil ||
                    incoming["playbackRate"] != nil
                anchorAtReceipt = anchorFieldsChanged && incoming["timestamp"] == nil &&
                    incoming["timestampEpochMicros"] == nil
                if !sourceChanged, !trackChanged, anchorAtReceipt,
                   Self.seconds(incoming, secondsKey: "elapsedTime",
                                microsKey: "elapsedTimeMicros") == nil {
                    continuityElapsed = previousSnapshot?.position(at: receipt)
                }
            }
        }

        if anchorAtReceipt {
            merged.removeValue(forKey: "timestamp")
            merged["timestampEpochMicros"] = (receipt * 1_000_000).rounded()
            if let continuityElapsed = continuityElapsed {
                merged.removeValue(forKey: "elapsedTime")
                merged["elapsedTimeMicros"] = (continuityElapsed * 1_000_000).rounded()
            }
        }

        if let next = Self.snapshot(from: merged, receivedAt: receipt,
                                    anchorAtReceipt: anchorAtReceipt,
                                    continuityElapsed: continuityElapsed) {
            payload = merged
            snapshot = next
            return true
        }
        if isDiff {
            payload = merged
            snapshot = nil
            return true
        }
        return false
    }

    private static let trackScopedKeys = [
        "title", "artist", "album", "artworkData", "artworkMimeType", "duration",
        "durationMicros", "elapsedTime", "elapsedTimeMicros", "timestamp",
        "timestampEpochMicros", "playbackRate", "prohibitsSkip", "uniqueIdentifier",
        "contentItemIdentifier", "radioStationIdentifier"
    ]

    private static func snapshot(from payload: [String: Any], receivedAt: Double,
                                 anchorAtReceipt: Bool,
                                 continuityElapsed: Double?) -> MediaSnapshot? {
        guard let source = sourceID(in: payload), !source.isEmpty,
              let title = payload["title"] as? String,
              let playing = bool(payload["playing"]) else { return nil }

        let duration = seconds(payload, secondsKey: "duration", microsKey: "durationMicros")
            .flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let elapsedValue = continuityElapsed ??
            seconds(payload, secondsKey: "elapsedTime", microsKey: "elapsedTimeMicros") ?? 0
        let elapsed = elapsedValue.isFinite ? max(0, elapsedValue) : 0
        let timestamp = anchorAtReceipt ? receivedAt : (timestampSeconds(payload) ?? receivedAt)
        let rawRate = number(payload["playbackRate"])
        let rate = playing ? max(0, rawRate?.isFinite == true ? rawRate! : 1) : 0
        let prohibitsSkip = bool(payload["prohibitsSkip"])
        let knownSkipSources: Set<String> = [
            "com.apple.Music",
            "com.spotify.client",
            "com.netease.163music",
            "com.tencent.QQMusicMac"
        ]
        let skipIsKnownAvailable = prohibitsSkip.map { !$0 } ?? knownSkipSources.contains(source)
        let artwork = (payload["artworkData"] as? String).flatMap {
            Data(base64Encoded: $0, options: [.ignoreUnknownCharacters])
        }

        return MediaSnapshot(
            bundleID: source,
            title: title,
            artist: payload["artist"] as? String ?? "",
            album: payload["album"] as? String ?? "",
            artwork: artwork,
            isPlaying: playing,
            duration: duration,
            elapsed: duration.map { min($0, elapsed) } ?? elapsed,
            observedAt: playing && timestamp.isFinite ? timestamp : receivedAt,
            rate: rate,
            canPlayPause: true,
            canSkipNext: skipIsKnownAvailable,
            canSkipPrevious: skipIsKnownAvailable,
            canSeek: duration != nil
        )
    }

    private static func trackChanged(from old: [String: Any], to new: [String: Any]) -> Bool {
        let oldStable = stableTrackID(in: old)
        let newStable = stableTrackID(in: new)
        if oldStable != nil || newStable != nil { return oldStable != newStable }
        return old["title"] as? String != new["title"] as? String
    }

    private static func sourceID(in payload: [String: Any]) -> String? {
        let parent = payload["parentApplicationBundleIdentifier"] as? String
        return parent?.isEmpty == false ? parent : payload["bundleIdentifier"] as? String
    }

    private static func stableTrackID(in payload: [String: Any]) -> String? {
        for key in ["uniqueIdentifier", "contentItemIdentifier", "radioStationIdentifier"] {
            if let value = payload[key] as? String, !value.isEmpty { return "\(key):\(value)" }
            if let value = number(payload[key]), value.isFinite { return "\(key):\(value)" }
        }
        return nil
    }

    private static func timestampSeconds(_ payload: [String: Any]) -> Double? {
        if let micros = number(payload["timestampEpochMicros"]), micros.isFinite {
            return micros / 1_000_000
        }
        if let seconds = number(payload["timestamp"]), seconds.isFinite { return seconds }
        guard let value = payload["timestamp"] as? String else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date.timeIntervalSince1970 }
        return ISO8601DateFormatter().date(from: value)?.timeIntervalSince1970
    }

    private static func seconds(_ payload: [String: Any], secondsKey: String,
                                microsKey: String) -> Double? {
        if let micros = number(payload[microsKey]), micros.isFinite { return micros / 1_000_000 }
        return number(payload[secondsKey])
    }

    private static func number(_ value: Any?) -> Double? {
        guard let value = value as? NSNumber,
              CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        return value.doubleValue
    }

    private static func bool(_ value: Any?) -> Bool? {
        guard let value = value as? NSNumber,
              CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return value.boolValue
    }
}

/// Owns reducer state for exactly one adapter stream generation.
public struct MediaStreamSession {
    public private(set) var activeGeneration: Int?
    private var reducer = MediaStateReducer()

    public var snapshot: MediaSnapshot? { reducer.snapshot }

    public init() {}

    public mutating func begin(generation: Int) {
        activeGeneration = generation
        reducer.reset()
    }

    @discardableResult
    public mutating func consume(_ data: Data, generation: Int,
                                 receivedAt: Double = Date().timeIntervalSince1970) -> Bool {
        guard activeGeneration == generation else { return false }
        return reducer.consume(data, receivedAt: receivedAt)
    }

    @discardableResult
    public mutating func end(generation: Int) -> Bool {
        guard activeGeneration == generation else { return false }
        activeGeneration = nil
        reducer.reset()
        return true
    }

    public mutating func reset() {
        activeGeneration = nil
        reducer.reset()
    }
}
