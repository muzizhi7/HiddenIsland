import AppKit
import SwiftUI
import IslandCore
import ServiceManagement
import Combine

enum IslandDetailSection: String, CaseIterable {
    case music, tasks, files, timer
    var title: String {
        switch self { case .music: return "音乐"; case .tasks: return "任务"; case .files: return "文件"; case .timer: return "计时" }
    }
    var symbol: String {
        switch self { case .music: return "music.note"; case .tasks: return "waveform.path"; case .files: return "tray"; case .timer: return "timer" }
    }
}

final class AppModel: ObservableObject {
    private let defaults: UserDefaults
    @Published var showTasks: Bool { didSet { defaults.set(showTasks, forKey: "showTasks") } }
    @Published var showMusic: Bool { didSet { defaults.set(showMusic, forKey: "showMusic"); showMusic ? media.start() : media.stop() } }
    @Published var showShelf: Bool {
        didSet {
            defaults.set(showShelf, forKey: "showShelf")
            if !showShelf { shelfDragActive = false; if detailSection == .files { expanded = false; detailSection = .tasks } }
        }
    }
    @Published var showCountdown: Bool {
        didSet {
            defaults.set(showCountdown, forKey: "showCountdown")
            countdown.setEnabled(showCountdown)
            if !showCountdown && detailSection == .timer { expanded = false; detailSection = .tasks }
        }
    }
    @Published var recordHistory: Bool { didSet { defaults.set(recordHistory, forKey: "recordHistory") } }
    @Published var hoverMusicControls: Bool { didSet { defaults.set(hoverMusicControls, forKey: "hoverMusicControls") } }
    @Published var showCompleted: Bool { didSet { defaults.set(showCompleted, forKey: "showCompleted") } }
    @Published var showInFullscreen: Bool { didSet { defaults.set(showInFullscreen, forKey: "showInFullscreen") } }
    @Published var compact: Bool { didSet { defaults.set(compact, forKey: "compact") } }
    @Published var enabledApps: Set<String> { didSet { defaults.set(Array(enabledApps), forKey: "enabledApps") } }
    var ledger = TaskLedger() {
        didSet { if ledger.records != oldValue.records { objectWillChange.send() } }
    }
    @Published var lastSeen: [String: Double] = [:]
    @Published var integrationStatus: [String: String] = [:]
    @Published var hookInstalled: Set<String> = []
    @Published var busy: Set<String> = []
    @Published var message: String?
    @Published var expanded = false
    @Published var detailSection: IslandDetailSection = .tasks
    @Published var showRecentTasks = false
    @Published var shelfDragActive = false
    @Published var actionError: String?
    @Published var previewMusic: MediaSnapshot?
    var now: Double { Date().timeIntervalSince1970 }
    @Published var preview = false
    @Published var launchAtLogin = false
    let dataDirectory: URL
    let shelf: ShelfStore
    let countdown: CountdownStore
    let history: TaskHistoryStore
    let media = MediaMonitor()
    private var mediaSubscription: AnyCancellable?
    private var utilitySubscriptions: Set<AnyCancellable> = []
    private var timer: Timer?
    private var previewUntil: Double = 0
    private var reportedReadError = false
    private var lastVisibleTaskIDs: [String] = []

    init(defaults: UserDefaults = .standard, directory: URL? = nil, startServices: Bool = true) {
        self.defaults = defaults
        defaults.register(defaults: ["showTasks": true, "showMusic": true, "hoverMusicControls": true, "showCompleted": true,
                                     "showInFullscreen": false, "compact": true, "showShelf": true, "showCountdown": true, "recordHistory": true,
                                     "enabledApps": AppSource.all.map(\.id)])
        showTasks = defaults.bool(forKey: "showTasks")
        showMusic = defaults.bool(forKey: "showMusic")
        showShelf = defaults.bool(forKey: "showShelf")
        showCountdown = defaults.bool(forKey: "showCountdown")
        recordHistory = defaults.bool(forKey: "recordHistory")
        hoverMusicControls = defaults.bool(forKey: "hoverMusicControls")
        showCompleted = defaults.bool(forKey: "showCompleted")
        showInFullscreen = defaults.bool(forKey: "showInFullscreen")
        compact = defaults.bool(forKey: "compact")
        enabledApps = Set(defaults.stringArray(forKey: "enabledApps") ?? [])
        let override = ProcessInfo.processInfo.environment["HIDDEN_ISLAND_DATA_DIR"]
        dataDirectory = directory ?? override.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/HiddenIsland")
        shelf = ShelfStore(directory: dataDirectory)
        countdown = CountdownStore(directory: dataDirectory)
        history = TaskHistoryStore(directory: dataDirectory)
        countdown.soundEnabled = defaults.bool(forKey: "countdownSoundEnabled")
        countdown.setEnabled(showCountdown)
        launchAtLogin = SMAppService.mainApp.status == .enabled
        do {
            try FileManager.default.createDirectory(at: dataDirectory.appendingPathComponent("events"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch { message = "无法打开任务事件目录：\(error.localizedDescription)" }
        if startServices { timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.ledger.markDisconnected()
        }
        if startServices { refreshIntegrations() }
        mediaSubscription = media.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        for publisher in [shelf.objectWillChange, countdown.objectWillChange, history.objectWillChange] {
            publisher.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &utilitySubscriptions)
        }
        countdown.$soundEnabled.dropFirst().sink { defaults.set($0, forKey: "countdownSoundEnabled") }.store(in: &utilitySubscriptions)
        if startServices && showMusic { media.start() }
    }

    var visibleTasks: [TaskRecord] { ledger.visibleTasks(enabledApps: enabledApps, showCompleted: showCompleted, now: now) }
    var allVisibleTasks: [TaskRecord] { ledger.tasks.filter { enabledApps.contains($0.appId) || $0.isDemo } }
    var islandTasks: [TaskRecord] {
        var apps: Set<String> = []
        return visibleTasks.filter { apps.insert($0.appId).inserted }
    }
    var connectedCount: Int { lastSeen.keys.filter { enabledApps.contains($0) }.count }
    var activeCount: Int { visibleTasks.filter { $0.status == .running || $0.status == .waiting }.count }
    var displayedTasks: [TaskRecord] { showTasks || preview ? visibleTasks : [] }
    var displayedMusic: MediaSnapshot? { previewMusic ?? (showMusic ? media.snapshot : nil) }
    var hasActivity: Bool {
        !displayedTasks.isEmpty || displayedMusic != nil || (showShelf && !shelf.items.isEmpty) ||
            (showCountdown && countdown.isActive) || expanded || shelfDragActive
    }
    var availableSections: [IslandDetailSection] { [.music, .tasks] + (showShelf ? [.files] : []) + (showCountdown ? [.timer] : []) }
    var compactSections: [IslandDetailSection] {
        var sections: [IslandDetailSection] = []
        if displayedMusic != nil { sections.append(.music) }
        if !displayedTasks.isEmpty { sections.append(.tasks) }
        if showCountdown && countdown.isActive { sections.append(.timer) }
        if showShelf && !shelf.items.isEmpty { sections.append(.files) }
        if expanded && availableSections.contains(detailSection) && !sections.contains(detailSection) { sections.append(detailSection) }
        if shelfDragActive && showShelf { sections.removeAll { $0 == .files }; return Array(sections.prefix(2)) + [.files] }
        return Array(sections.prefix(3))
    }
    var utilityCount: Int { compactSections.filter { $0 == .files || $0 == .timer }.count }
    var detailHeight: CGFloat {
        switch detailSection {
        case .music: return 212
        case .tasks: return 284
        case .files: return 280
        case .timer: return 274
        }
    }

    func openDetail(_ section: IslandDetailSection) {
        guard availableSections.contains(section) else { return }
        actionError = nil
        if expanded && detailSection == section { expanded = false }
        else { detailSection = section; expanded = true }
    }

    func presentDetail(_ section: IslandDetailSection) {
        guard availableSections.contains(section) else { return }
        actionError = nil
        detailSection = section
        expanded = true
    }

    func toggleDetail() {
        if expanded { expanded = false }
        else {
            if displayedTasks.contains(where: { $0.status == .waiting || $0.status == .failed }) { detailSection = .tasks }
            else { detailSection = compactSections.first ?? (showShelf ? .files : .tasks) }
            expanded = true
        }
    }

    func musicCommand(_ command: MediaCommand) {
        if var sample = previewMusic {
            sample.elapsed = sample.position(at: Date().timeIntervalSince1970)
            sample.observedAt = Date().timeIntervalSince1970
            switch command {
            case .playPause: sample.isPlaying.toggle()
            case .next, .previous: sample.elapsed = 0
            case .seek(let time): sample.elapsed = time
            }
            previewMusic = sample
        } else { media.send(command) }
    }

    func toggle(_ id: String, enabled: Bool) {
        if enabled { enabledApps.insert(id) } else { enabledApps.remove(id) }
    }

    func tick() {
        if preview && now > previewUntil { stopPreview() }
        let folder = dataDirectory.appendingPathComponent("events")
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            var incoming: [(URL, TaskEvent)] = []
            for url in urls.filter({ $0.pathExtension == "json" }).prefix(500) {
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 0) <= 32768 else { continue }
                do {
                    let event = try JSONDecoder().decode(TaskEvent.self, from: Data(contentsOf: url))
                    if event.timestamp <= now + 60 && now - event.timestamp < 86400 { incoming.append((url, event)) }
                    else { try FileManager.default.removeItem(at: url) }
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    if !reportedReadError { message = "已忽略一个无法识别的任务事件。"; reportedReadError = true }
                }
            }
            for (url, event) in incoming.sorted(by: { $0.1.timestamp < $1.1.timestamp }) {
                let accepted = ledger.ingest(event)
                if accepted && event.isDemo != true {
                    lastSeen[event.appId] = event.timestamp
                    integrationStatus[event.appId] = "已收到真实事件"
                    if recordHistory { history.record(ledger.tasks, now: now) }
                }
                try? FileManager.default.removeItem(at: url)
            }
        } catch {
            if !reportedReadError { message = "任务事件读取失败：\(error.localizedDescription)"; reportedReadError = true }
        }
        ledger.expire(now: now)
        if recordHistory { history.record(ledger.tasks, now: now) }
        if showCountdown { countdown.tick(now: now) }
        let visibleIDs = visibleTasks.map(\.id)
        if lastVisibleTaskIDs != visibleIDs {
            lastVisibleTaskIDs = visibleIDs
            objectWillChange.send()
        }
    }

    func startPreview() {
        stopPreview()
        preview = true
        previewUntil = Date().timeIntervalSince1970 + 60
        ledger.ingest(TaskEvent(appId: "codex", sessionId: "appearance-preview", kind: "started", phase: "running", timestamp: now, project: "外观预览", isDemo: true))
    }

    func stopPreview() {
        for task in ledger.tasks where task.isDemo { ledger.dismiss(task.id) }
        preview = false
        previewMusic = nil
        expanded = false
    }

    func startMusicPreview() {
        startPreview()
        previewUntil = Date().timeIntervalSince1970 + 180
        var sample = MediaSnapshot()
        sample.bundleID = "com.apple.Music"
        sample.title = "音乐与任务"
        sample.artist = "外观预览"
        sample.isPlaying = true
        sample.duration = 240
        sample.elapsed = 68
        sample.observedAt = Date().timeIntervalSince1970
        sample.rate = 1
        sample.canPlayPause = true
        sample.canSkipNext = true
        sample.canSkipPrevious = true
        sample.canSeek = true
        previewMusic = sample
        detailSection = .music
    }

    func dismiss(_ task: TaskRecord) { ledger.dismiss(task.id) }
    func clearFinished() { for task in ledger.tasks where task.status.isTerminal || task.status == .unknown { ledger.dismiss(task.id) } }

    func openApp(_ id: String) {
        let source = AppSource.find(id)
        if let url = source.applicationURL { NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) }
        else if source.cli != nil, let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.openApplication(at: terminal, configuration: NSWorkspace.OpenConfiguration())
        }
        expanded = false
    }

    func openTask(_ task: TaskRecord) {
        if task.appId == "codex", let url = TaskNavigation.codexThreadURL(sessionID: task.sessionId), NSWorkspace.shared.open(url) {
            expanded = false
        } else { openApp(task.appId) }
    }

    func revealTaskPath(_ path: String) {
        guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path) else {
            actionError = "文件或项目已移动，无法找到原路径。"
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func openTaskPath(_ path: String) {
        guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path) else {
            actionError = "结果文件已移动，无法找到原路径。"
            return
        }
        if !NSWorkspace.shared.open(URL(fileURLWithPath: path)) { actionError = "无法打开结果文件。" }
    }

    func copySession(_ task: TaskRecord) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(task.sessionId, forType: .string)
    }

    var bridgeURL: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("bridge/island_bridge.py")
    }

    func bridge(_ arguments: [String], completion: @escaping (Bool, [String: Any]) -> Void) {
        guard let script = bridgeURL, FileManager.default.fileExists(atPath: script.path) else {
            completion(false, ["message": "接入组件缺失，请使用完整 .app 启动。"]); return
        }
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = [script.path] + arguments
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let result = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                DispatchQueue.main.async { completion(process.terminationStatus == 0, result) }
            } catch { DispatchQueue.main.async { completion(false, ["message": error.localizedDescription]) } }
        }
    }

    func refreshIntegrations() {
        for source in AppSource.all where source.id != "terminal" {
            bridge(["status", "--app", source.id]) { [weak self] ok, result in
                guard let self = self else { return }
                if result["error"] != nil || !ok {
                    self.integrationStatus[source.id] = "接入配置异常"
                    self.hookInstalled.remove(source.id)
                } else if result["installed"] as? Bool == true {
                    self.hookInstalled.insert(source.id)
                    self.integrationStatus[source.id] = self.lastSeen[source.id] != nil ? "已收到真实事件" : (source.id == "codex" ? "已配置 · 请在 Codex 信任 hooks" : "已配置 · 等待首个事件")
                } else {
                    self.hookInstalled.remove(source.id)
                    self.integrationStatus[source.id] = self.lastSeen[source.id] != nil ? "曾收到事件 · 当前未配置" : "尚未接入"
                }
            }
        }
    }

    func configure(_ source: AppSource, install: Bool) {
        busy.insert(source.id)
        bridge([install ? "install" : "uninstall", "--app", source.id]) { [weak self] ok, result in
            guard let self = self else { return }
            self.busy.remove(source.id)
            if ok {
                self.message = install ? (source.id == "codex" ? "Codex 接入已配置，请在 Codex 的 hooks 页面审阅并信任。" : "\(source.name) 接入已配置，等待下一次任务事件。") : "已移除 \(source.name) 的隐岛接入。"
            } else { self.message = "接入配置失败：" + (result["message"] as? String ?? "未知错误") }
            if ok && !install { self.lastSeen.removeValue(forKey: source.id) }
            self.refreshIntegrations()
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLogin = SMAppService.mainApp.status == .enabled
            if SMAppService.mainApp.status == .requiresApproval { message = "请在系统设置的登录项中允许隐岛。" }
        } catch { message = "登录启动设置失败：\(error.localizedDescription)" }
    }
}
