import Foundation

public struct CountdownState: Codable, Equatable {
    public enum Phase: String, Codable {
        case idle
        case running
        case paused
        case finished
    }

    public static let minimumDuration: TimeInterval = 1
    public static let maximumDuration: TimeInterval = 24 * 60 * 60

    public private(set) var phase: Phase
    public private(set) var duration: TimeInterval
    public private(set) var deadline: TimeInterval?
    public private(set) var pausedRemaining: TimeInterval?

    public init() {
        phase = .idle
        duration = 0
        deadline = nil
        pausedRemaining = nil
    }

    @discardableResult
    public mutating func start(seconds: TimeInterval, now: TimeInterval) -> Bool {
        guard Self.validDuration(seconds), now.isFinite else { return false }
        phase = .running
        duration = seconds
        deadline = now + seconds
        pausedRemaining = nil
        return true
    }

    public mutating func pause(now: TimeInterval) {
        guard phase == .running, now.isFinite else { return }
        let value = remaining(at: now)
        if value <= 0 {
            phase = .finished
            deadline = nil
            pausedRemaining = nil
        } else {
            phase = .paused
            deadline = nil
            pausedRemaining = value
        }
    }

    @discardableResult
    public mutating func resume(now: TimeInterval) -> Bool {
        guard phase == .paused, now.isFinite, let value = pausedRemaining,
              Self.validDuration(value) else { return false }
        phase = .running
        deadline = now + value
        pausedRemaining = nil
        return true
    }

    @discardableResult
    public mutating func add(seconds: TimeInterval, now: TimeInterval) -> Bool {
        guard seconds.isFinite, seconds > 0, now.isFinite,
              phase == .running || phase == .paused else { return false }
        let current = remaining(at: now)
        let updated = current + seconds
        guard updated <= Self.maximumDuration else { return false }
        duration = min(Self.maximumDuration, duration + seconds)
        if phase == .running {
            deadline = now + updated
        } else {
            pausedRemaining = updated
        }
        return true
    }

    public mutating func cancel() {
        self = CountdownState()
    }

    @discardableResult
    public mutating func tick(now: TimeInterval) -> Bool {
        guard phase == .running, now.isFinite, remaining(at: now) <= 0 else { return false }
        phase = .finished
        deadline = nil
        pausedRemaining = nil
        return true
    }

    public func remaining(at now: TimeInterval) -> TimeInterval {
        switch phase {
        case .running:
            guard now.isFinite, let deadline, deadline.isFinite else { return 0 }
            return max(0, deadline - now)
        case .paused:
            return max(0, pausedRemaining ?? 0)
        case .idle, .finished:
            return 0
        }
    }

    public func fraction(at now: TimeInterval) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        return min(1, max(0, remaining(at: now) / duration))
    }

    public var isValidStoredState: Bool {
        guard duration.isFinite, duration >= 0, duration <= Self.maximumDuration else { return false }
        switch phase {
        case .idle:
            return duration == 0 && deadline == nil && pausedRemaining == nil
        case .running:
            return duration >= Self.minimumDuration && deadline?.isFinite == true && pausedRemaining == nil
        case .paused:
            return duration >= Self.minimumDuration && deadline == nil &&
                pausedRemaining?.isFinite == true && (pausedRemaining ?? 0) >= Self.minimumDuration &&
                (pausedRemaining ?? 0) <= Self.maximumDuration
        case .finished:
            return duration >= Self.minimumDuration && deadline == nil && pausedRemaining == nil
        }
    }

    private static func validDuration(_ value: TimeInterval) -> Bool {
        value.isFinite && value >= minimumDuration && value <= maximumDuration
    }
}
