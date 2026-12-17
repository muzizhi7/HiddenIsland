import Foundation

public struct TaskEvent: Codable {
    public var schemaVersion: Int
    public var eventId: String
    public var appId: String
    public var sessionId: String
    public var turnId: String?
    public var kind: String
    public var phase: String
    public var timestamp: Double
    public var project: String
    public var progress: Double?
    public var isDemo: Bool?
    public var workingDirectory: String?
    public var resultPaths: [String]?

    public init(appId: String, sessionId: String, turnId: String? = nil, kind: String,
                phase: String = "thinking", timestamp: Double, project: String = "",
                progress: Double? = nil, isDemo: Bool = false,
                workingDirectory: String? = nil, resultPaths: [String]? = nil) {
        self.schemaVersion = 1
        self.eventId = UUID().uuidString
        self.appId = appId
        self.sessionId = sessionId
        self.turnId = turnId
        self.kind = kind
        self.phase = phase
        self.timestamp = timestamp
        self.project = project
        self.progress = progress
        self.isDemo = isDemo
        self.workingDirectory = workingDirectory
        self.resultPaths = resultPaths
    }
}

public enum TaskStatus: String, Codable {
    case running, waiting, completed, failed, cancelled, unknown
    public var isTerminal: Bool { self == .completed || self == .failed || self == .cancelled }
}

public struct TaskRecord: Identifiable, Equatable, Codable {
    public var id: String
    public var appId: String
    public var sessionId: String
    public var turnId: String?
    public var project: String
    public var status: TaskStatus
    public var phase: String
    public var startedAt: Double
    public var updatedAt: Double
    public var progress: Double?
    public var isDemo: Bool
    public var workingDirectory: String?
    public var resultPaths: [String]?

    public init(id: String, appId: String, sessionId: String, turnId: String? = nil,
                project: String, status: TaskStatus, phase: String, startedAt: Double,
                updatedAt: Double, progress: Double? = nil, isDemo: Bool = false,
                workingDirectory: String? = nil, resultPaths: [String]? = nil) {
        self.id = id
        self.appId = appId
        self.sessionId = sessionId
        self.turnId = turnId
        self.project = project
        self.status = status
        self.phase = phase
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.progress = progress
        self.isDemo = isDemo
        self.workingDirectory = workingDirectory
        self.resultPaths = resultPaths
    }
}

public struct TaskLedger {
    public private(set) var records: [String: TaskRecord] = [:]
    private var seen: Set<String> = []
    private var seenOrder: [String] = []
    private var sessionEndedAt: [String: Double] = [:]
    public var tasks: [TaskRecord] {
        records.values.sorted {
            let priority: [TaskStatus: Int] = [.waiting: 0, .failed: 1, .running: 2, .unknown: 3, .completed: 4, .cancelled: 5]
            if priority[$0.status] != priority[$1.status] { return priority[$0.status]! < priority[$1.status]! }
            return $0.updatedAt > $1.updatedAt
        }
    }
    public init() {}
    @discardableResult public mutating func ingest(_ event: TaskEvent) -> Bool {
        let apps = ["codex", "cursor", "claude", "gemini", "windsurf", "opencode", "copilot", "terminal"]
        let states: [String: TaskStatus] = ["started": .running, "activity": .running, "waiting": .waiting,
                                            "completed": .completed, "failed": .failed, "cancelled": .cancelled, "ended": .unknown]
        guard event.schemaVersion == 1, apps.contains(event.appId), let status = states[event.kind],
              !event.sessionId.isEmpty, event.sessionId.count <= 256,
              !event.eventId.isEmpty, event.eventId.count <= 256,
              (event.turnId?.count ?? 0) <= 256, event.timestamp.isFinite, event.timestamp > 0,
              !seen.contains(event.eventId) else { return false }
        seen.insert(event.eventId)
        seenOrder.append(event.eventId)
        if seenOrder.count > 4096 { seen.remove(seenOrder.removeFirst()) }

        let sessionKey = [event.appId, event.sessionId].map { "\($0.count):\($0)" }.joined()
        if event.kind == "ended" {
            guard event.timestamp > (sessionEndedAt[sessionKey] ?? 0) else { return false }
            sessionEndedAt[sessionKey] = event.timestamp
            if sessionEndedAt.count > 512, let oldest = sessionEndedAt.min(by: { $0.value < $1.value }) { sessionEndedAt.removeValue(forKey: oldest.key) }
            for (key, var task) in records where task.appId == event.appId && task.sessionId == event.sessionId && !task.status.isTerminal && event.timestamp >= task.updatedAt {
                task.status = .unknown
                task.phase = "unknown"
                task.updatedAt = event.timestamp
                records[key] = task
            }
            return true
        }
        guard event.timestamp > (sessionEndedAt[sessionKey] ?? 0) else { return false }
        let key = [event.appId, event.sessionId, event.turnId ?? ""].map { "\($0.count):\($0)" }.joined()
        let previous = records[key]
        guard previous == nil || event.timestamp >= previous!.updatedAt else { return false }
        if let previous = previous, (previous.status == .failed || previous.status == .cancelled), event.kind != "started" { return false }
        if let previous = previous, previous.status.isTerminal, event.timestamp == previous.updatedAt,
           event.kind != "started", !status.isTerminal { return false }
        let phases = ["thinking", "reading", "writing", "running", "searching", "compacting", "waiting", "finished", "unknown"]
        let progress = event.progress.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
        let project = String(event.project.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(String.init).joined().prefix(100))
        let resetClock = event.kind == "started" && (previous?.status.isTerminal == true || event.turnId == nil)
        let suppliedWorkingDirectory = Self.localPath(event.workingDirectory)
        let workingDirectory = suppliedWorkingDirectory ?? (resetClock ? nil : previous?.workingDirectory)
        let suppliedResults = event.resultPaths.map { Self.localPaths($0) }
        let resultPaths = suppliedResults ?? (resetClock ? nil : previous?.resultPaths)
        records[key] = TaskRecord(id: key, appId: event.appId, sessionId: event.sessionId, turnId: event.turnId,
                                  project: project, status: status, phase: phases.contains(event.phase) ? event.phase : "unknown",
                                  startedAt: resetClock ? event.timestamp : (previous?.startedAt ?? event.timestamp), updatedAt: event.timestamp,
                                  progress: progress, isDemo: event.isDemo == true,
                                  workingDirectory: workingDirectory, resultPaths: resultPaths)
        if records.count > 256, let oldest = records.values.min(by: { $0.updatedAt < $1.updatedAt }) { records.removeValue(forKey: oldest.id) }
        return true
    }
    public mutating func expire(now: Double) {
        for (id, var task) in records where task.status == .running && now - task.updatedAt > 900 {
            task.status = .unknown
            task.phase = "unknown"
            records[id] = task
        }
    }
    public mutating func markDisconnected() {
        for (id, var task) in records where task.status == .running || task.status == .waiting {
            task.status = .unknown
            task.phase = "unknown"
            records[id] = task
        }
    }
    public mutating func dismiss(_ id: String) { records.removeValue(forKey: id) }
    public func visibleTasks(enabledApps: Set<String>, showCompleted: Bool, now: Double) -> [TaskRecord] {
        tasks.filter {
            guard enabledApps.contains($0.appId) || $0.isDemo else { return false }
            if $0.status == .completed || $0.status == .cancelled { return showCompleted && now - $0.updatedAt < 8 }
            return true
        }
    }

    private static func localPath(_ value: String?) -> String? {
        guard let value = value, !value.isEmpty, value.count <= 4096,
              value.first == "/", !value.contains("\0"), !value.contains("://") else { return nil }
        let normalized = URL(fileURLWithPath: value).standardizedFileURL.path
        return normalized.count <= 4096 ? normalized : nil
    }

    private static func localPaths(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.prefix(20).compactMap { localPath($0) }.filter { seen.insert($0).inserted }
    }
}
