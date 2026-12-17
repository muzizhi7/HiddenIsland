import Combine
import Foundation
import IslandCore

public final class TaskHistoryStore: ObservableObject {
    private struct Snapshot: Codable {
        var entries: [TaskRecord]
        var tombstones: [String: Double]
    }

    @Published public private(set) var entries: [TaskRecord] = []
    @Published public private(set) var error: String?

    private let directory: URL
    private let fileURL: URL
    private var tombstones: [String: Double] = [:]

    public init(directory: URL, now: Double = Date().timeIntervalSince1970) {
        self.directory = directory
        self.fileURL = directory.appendingPathComponent("history.json")
        load(now: now)
    }

    public static func historyID(for task: TaskRecord) -> String {
        "\(task.id.count):\(task.id)\(String(task.startedAt).count):\(task.startedAt)"
    }

    public func record(_ tasks: [TaskRecord], now: Double) {
        guard now.isFinite else { return }
        var byID: [String: TaskRecord] = [:]
        for entry in entries { byID[Self.historyID(for: entry)] = entry }
        for task in tasks where Self.isValid(task, now: now) {
            let id = Self.historyID(for: task)
            if task.updatedAt <= (tombstones[id] ?? -.infinity) { continue }
            if let prior = byID[id] {
                if task.updatedAt < prior.updatedAt || task == prior { continue }
                if task.updatedAt == prior.updatedAt, prior.status == .unknown,
                   task.status == .running || task.status == .waiting { continue }
            }
            byID[id] = task
        }
        let cutoff = now - 7 * 24 * 60 * 60
        let nextEntries = Self.trimmedEntries(Array(byID.values), cutoff: cutoff)
        let nextTombstones = Self.trimmedTombstones(tombstones, cutoff: cutoff)
        guard nextEntries != entries || nextTombstones != tombstones else { return }
        publishIfPersisted(entries: nextEntries, tombstones: nextTombstones)
    }

    public func remove(_ task: TaskRecord) {
        let id = Self.historyID(for: task)
        var nextTombstones = tombstones
        nextTombstones[id] = max(nextTombstones[id] ?? -.infinity, task.updatedAt)
        let nextEntries = entries.filter { Self.historyID(for: $0) != id }
        publishIfPersisted(entries: nextEntries, tombstones: Self.boundedTombstones(nextTombstones))
    }

    public func clear() {
        var nextTombstones = tombstones
        for task in entries {
            let id = Self.historyID(for: task)
            nextTombstones[id] = max(nextTombstones[id] ?? -.infinity, task.updatedAt)
        }
        publishIfPersisted(entries: [], tombstones: Self.boundedTombstones(nextTombstones))
    }

    private func load(now: Double) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: fileURL))
            guard now.isFinite, snapshot.entries.allSatisfy({ Self.isValid($0, now: now) }),
                  snapshot.tombstones.allSatisfy({ Self.isValidTombstone($0.key, timestamp: $0.value, now: now) }) else {
                throw ValidationError.invalidFields
            }
            var identities = Set<String>()
            guard snapshot.entries.allSatisfy({ identities.insert(Self.historyID(for: $0)).inserted }) else {
                throw ValidationError.duplicateIdentity
            }
            let cutoff = now - 7 * 24 * 60 * 60
            tombstones = Self.trimmedTombstones(snapshot.tombstones, cutoff: cutoff)
            entries = Self.trimmedEntries(snapshot.entries.map { task in
                guard task.status == .running || task.status == .waiting else { return task }
                var restored = task
                restored.status = .unknown
                restored.phase = "unknown"
                return restored
            }, cutoff: cutoff)
            if entries != snapshot.entries || tombstones != snapshot.tombstones {
                _ = persist(entries: entries, tombstones: tombstones)
            }
        } catch {
            self.error = "无法读取近期任务记录：\(error.localizedDescription)"
            let stamp = String(Int(Date().timeIntervalSince1970)) + "-" + UUID().uuidString
            let evidence = directory.appendingPathComponent("history.corrupt-\(stamp).json")
            do { try FileManager.default.moveItem(at: fileURL, to: evidence) }
            catch { self.error = "无法读取或保留近期任务记录：\(error.localizedDescription)" }
        }
    }

    private func publishIfPersisted(entries nextEntries: [TaskRecord], tombstones nextTombstones: [String: Double]) {
        guard persist(entries: nextEntries, tombstones: nextTombstones) else { return }
        entries = nextEntries
        tombstones = nextTombstones
    }

    @discardableResult
    private func persist(entries: [TaskRecord], tombstones: [String: Double]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(Snapshot(entries: entries, tombstones: tombstones))
            try data.write(to: fileURL, options: .atomic)
            error = nil
            return true
        } catch {
            self.error = "无法保存近期任务记录：\(error.localizedDescription)"
            return false
        }
    }

    private enum ValidationError: LocalizedError {
        case invalidFields
        case duplicateIdentity

        var errorDescription: String? {
            switch self {
            case .invalidFields: return "记录包含无效或不安全的字段"
            case .duplicateIdentity: return "记录包含重复的历史标识"
            }
        }
    }

    private static func isValid(_ task: TaskRecord, now: Double) -> Bool {
        let apps = Set(["codex", "cursor", "claude", "gemini", "windsurf", "opencode", "copilot", "terminal"])
        let phases = Set(["thinking", "reading", "writing", "running", "searching", "compacting", "waiting", "finished", "unknown"])
        guard !task.isDemo, apps.contains(task.appId) else { return false }
        guard !task.id.isEmpty, task.id.count <= 1024 else { return false }
        guard !task.sessionId.isEmpty, task.sessionId.count <= 256 else { return false }
        guard (task.turnId?.count ?? 0) <= 256 else { return false }
        guard task.project.count <= 100 else { return false }
        guard !task.project.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return false }
        guard phases.contains(task.phase) else { return false }
        guard task.startedAt.isFinite, task.updatedAt.isFinite else { return false }
        guard task.startedAt > 0, task.startedAt <= task.updatedAt, task.updatedAt <= now else { return false }
        if let progress = task.progress, !progress.isFinite || !(0...1).contains(progress) { return false }
        guard localPath(task.workingDirectory) == task.workingDirectory else { return false }
        guard let paths = task.resultPaths else { return true }
        return paths.count <= 20 && Set(paths).count == paths.count && paths.allSatisfy { localPath($0) == $0 }
    }

    private static func isValidTombstone(_ id: String, timestamp: Double, now: Double) -> Bool {
        !id.isEmpty && id.count <= 2048 && timestamp.isFinite && timestamp > 0 && timestamp <= now
    }

    private static func localPath(_ value: String?) -> String? {
        guard let value else { return nil }
        guard !value.isEmpty, value.count <= 4096, value.first == "/",
              !value.contains("\0"), !value.contains("://") else { return nil }
        let normalized = URL(fileURLWithPath: value).standardizedFileURL.path
        return normalized.count <= 4096 ? normalized : nil
    }

    private static func trimmedEntries(_ values: [TaskRecord], cutoff: Double) -> [TaskRecord] {
        let retained = values.filter { $0.updatedAt >= cutoff }
        let sorted = retained.sorted { left, right in
            if left.updatedAt != right.updatedAt { return left.updatedAt > right.updatedAt }
            return historyID(for: left) < historyID(for: right)
        }
        return Array(sorted.prefix(100))
    }

    private static func trimmedTombstones(_ values: [String: Double], cutoff: Double) -> [String: Double] {
        boundedTombstones(values.filter { $0.value >= cutoff })
    }

    private static func boundedTombstones(_ values: [String: Double]) -> [String: Double] {
        let sorted = values.sorted { left, right in
            if left.value != right.value { return left.value > right.value }
            return left.key < right.key
        }
        return Dictionary(uniqueKeysWithValues: sorted.prefix(256).map { ($0.key, $0.value) })
    }
}
