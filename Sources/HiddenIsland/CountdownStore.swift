import AppKit
import Combine
import Foundation
import IslandCore

public final class CountdownStore: ObservableObject {
    @Published public private(set) var state = CountdownState()
    @Published public private(set) var error: String?
    @Published public var soundEnabled = false

    private let fileURL: URL
    private let fileManager: FileManager

    public init(directory: URL, now: TimeInterval = Date().timeIntervalSince1970,
                fileManager: FileManager = .default) {
        self.fileManager = fileManager
        fileURL = directory.appendingPathComponent("countdown.json")
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            guard fileManager.fileExists(atPath: fileURL.path) else { return }
            let data = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder().decode(CountdownState.self, from: data)
            guard decoded.isValidStoredState else { throw StorageError.invalidState }
            state = decoded
            if state.tick(now: now) { persist() }
        } catch {
            preserveCorruptFile(in: directory)
            self.error = "计时数据无法读取，原文件已保留：\(error.localizedDescription)"
        }
    }

    public var isActive: Bool { state.phase != .idle }

    @discardableResult
    public func start(seconds: TimeInterval, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        var next = state
        guard next.start(seconds: seconds, now: now) else {
            error = "计时时长需为 1 秒至 24 小时"
            return false
        }
        state = next
        persist()
        return true
    }

    public func pause(now: TimeInterval = Date().timeIntervalSince1970) {
        let previous = state
        state.pause(now: now)
        if state != previous { persist() }
    }

    @discardableResult
    public func resume(now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        var next = state
        guard next.resume(now: now) else { return false }
        state = next
        persist()
        return true
    }

    @discardableResult
    public func add(seconds: TimeInterval, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        var next = state
        guard next.add(seconds: seconds, now: now) else {
            error = "加时后不能超过 24 小时"
            return false
        }
        state = next
        persist()
        return true
    }

    public func cancel() {
        guard state.phase != .idle else { return }
        state.cancel()
        persist()
    }

    public func acknowledgeCompletion() {
        guard state.phase == .finished else { return }
        state.cancel()
        persist()
    }

    @discardableResult
    public func tick(now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        guard state.tick(now: now) else { return false }
        persist()
        if soundEnabled { NSSound.beep() }
        return true
    }

    public func setEnabled(_ enabled: Bool, now: TimeInterval = Date().timeIntervalSince1970) {
        if !enabled { pause(now: now) }
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(state)
            try data.write(to: fileURL, options: .atomic)
            error = nil
        } catch let persistenceError {
            error = "计时数据无法保存：\(persistenceError.localizedDescription)"
        }
    }

    private func preserveCorruptFile(in directory: URL) {
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        let stamp = String(Int(Date().timeIntervalSince1970 * 1_000))
        let destination = directory.appendingPathComponent("countdown.corrupt-\(stamp).json")
        try? fileManager.copyItem(at: fileURL, to: destination)
    }

    private enum StorageError: LocalizedError {
        case invalidState
        var errorDescription: String? { "计时状态字段无效" }
    }
}
