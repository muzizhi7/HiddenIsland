import AppKit
import Combine
import Foundation
import IslandCore
import Darwin

final class MediaMonitor: ObservableObject {
    @Published private(set) var snapshot: MediaSnapshot?
    @Published private(set) var connection = "未连接"
    @Published private(set) var pendingCommand = false
    @Published var error: String?

    private struct AdapterPaths {
        let script: URL
        let framework: URL
    }

    final class ProcessRegistry {
        private let lock = NSLock()
        private var processes: [ObjectIdentifier: Process] = [:]
        private var epoch = 0

        func captureEpoch() -> Int {
            lock.lock()
            let current = epoch
            lock.unlock()
            return current
        }

        func launch(_ process: Process, epoch expectedEpoch: Int) throws -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard epoch == expectedEpoch else { return false }
            try process.run()
            processes[ObjectIdentifier(process)] = process
            return true
        }

        func remove(_ process: Process) {
            lock.lock()
            processes.removeValue(forKey: ObjectIdentifier(process))
            lock.unlock()
        }

        func cancelAll() {
            lock.lock()
            epoch &+= 1
            let active = Array(processes.values)
            processes.removeAll()
            lock.unlock()
            for process in active where process.isRunning {
                process.terminate()
                let pid = process.processIdentifier
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                    if process.isRunning { Darwin.kill(pid, SIGKILL) }
                }
            }
        }
    }

    private let ioQueue = DispatchQueue(label: "com.hiddenisland.media-stream", qos: .utility)
    private let processRegistry = ProcessRegistry()
    private var streamSession = MediaStreamSession()
    private var streamBuffer = Data()
    private var streamErrorBuffer = Data()
    private var streamProcess: Process?
    private var streamOutput: Pipe?
    private var streamError: Pipe?
    private var shouldRun = false
    private var generation = 0
    private var automaticRestarts = 0
    private let maximumLineBytes = 8 * 1024 * 1024

    func start() {
        onMain { [weak self] in self?.startOnMain() }
    }

    func stop() {
        onMain { [weak self] in self?.stopOnMain() }
    }

    func refresh() {
        onMain { [weak self] in self?.refreshOnMain() }
    }

    func send(_ command: MediaCommand) {
        onMain { [weak self] in self?.sendOnMain(command) }
    }

    func openPlayer() {
        onMain { [weak self] in
            guard let self = self, let bundleID = self.snapshot?.bundleID, !bundleID.isEmpty else {
                self?.error = "当前没有可打开的播放器。"
                return
            }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                self.error = "找不到当前播放器。"
                return
            }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, launchError in
                self.onMain {
                    if let launchError = launchError {
                        self.error = "无法打开播放器：\(launchError.localizedDescription)"
                    }
                }
            }
        }
    }

    private func startOnMain() {
        dispatchPrecondition(condition: .onQueue(.main))
        shouldRun = true
        automaticRestarts = 0
        if streamProcess?.isRunning == true { return }
        generation += 1
        launchStream(generation: generation)
    }

    private func stopOnMain() {
        dispatchPrecondition(condition: .onQueue(.main))
        shouldRun = false
        generation += 1
        pendingCommand = false
        snapshot = nil
        connection = "未连接"
        error = nil
        ioQueue.sync {
            streamSession.reset()
            streamBuffer.removeAll(keepingCapacity: false)
        }
        terminateStream()
        processRegistry.cancelAll()
    }

    private func refreshOnMain() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let paths = resolveAdapterPaths() else {
            reportMissingAdapter()
            return
        }
        if !shouldRun || streamProcess?.isRunning != true {
            shouldRun = true
            automaticRestarts = 0
            generation += 1
            launchStream(generation: generation)
        }
        let requestGeneration = generation
        runAdapter(paths: paths, arguments: ["get", "--micros"], timeout: 3) { [weak self] result in
            guard let self = self, self.generation == requestGeneration else { return }
            switch result {
            case .success(let data):
                self.ioQueue.async {
                    guard self.streamSession.activeGeneration == requestGeneration else { return }
                    let accepted = self.streamSession.consume(data, generation: requestGeneration)
                    let current = self.streamSession.snapshot
                    DispatchQueue.main.async {
                        guard self.generation == requestGeneration else { return }
                        if accepted {
                            self.snapshot = current
                            self.connection = "已连接"
                            self.error = nil
                        } else {
                            self.error = "播放器返回了无法识别的媒体状态。"
                        }
                    }
                }
            case .failure(let message):
                self.error = message
            }
        }
    }

    private func sendOnMain(_ command: MediaCommand) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !pendingCommand else { return }
        guard let displayed = snapshot else {
            error = "当前没有可控制的媒体。"
            return
        }
        let target = displayed.bundleID
        guard displayed.allows(command, expectedBundleID: target) else {
            error = "当前播放器不支持这个操作。"
            return
        }
        guard let paths = resolveAdapterPaths() else {
            reportMissingAdapter()
            return
        }

        pendingCommand = true
        error = nil
        let requestGeneration = generation
        runAdapter(paths: paths, arguments: ["get", "--micros", "--no-artwork"], timeout: 3) { [weak self] result in
            guard let self = self, self.generation == requestGeneration else { return }
            guard case .success(let data) = result else {
                self.pendingCommand = false
                if case .failure(let message) = result { self.error = message }
                return
            }
            var currentState = MediaStateReducer()
            guard currentState.consume(data),
                  let current = currentState.snapshot,
                  self.snapshot?.bundleID == target,
                  current.allows(command, expectedBundleID: target) else {
                self.pendingCommand = false
                self.error = "当前播放器已变化，请重试。"
                return
            }
            if case .seek = command, !current.hasSameTrack(as: displayed) {
                self.pendingCommand = false
                self.error = "当前曲目已变化，请重新拖动进度。"
                return
            }

            guard let arguments = self.arguments(for: command, snapshot: current) else {
                self.pendingCommand = false
                self.error = "当前播放器不支持这个操作。"
                return
            }
            self.runAdapter(paths: paths, arguments: arguments, timeout: 4) { [weak self] commandResult in
                guard let self = self, self.generation == requestGeneration else { return }
                self.pendingCommand = false
                switch commandResult {
                case .success:
                    self.error = nil
                    self.refreshOnMain()
                case .failure(let message):
                    self.error = message
                }
            }
        }
    }

    private func arguments(for command: MediaCommand, snapshot: MediaSnapshot) -> [String]? {
        switch command {
        case .playPause:
            return ["send", "2"]
        case .next:
            return ["send", "4"]
        case .previous:
            return ["send", "5"]
        case .seek(let seconds):
            guard snapshot.allows(command, expectedBundleID: snapshot.bundleID),
                  seconds <= Double(Int64.max) / 1_000_000 else { return nil }
            return ["seek", String(Int64((seconds * 1_000_000).rounded()))]
        }
    }

    private func launchStream(generation streamGeneration: Int) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard shouldRun, generation == streamGeneration else { return }
        guard let paths = resolveAdapterPaths() else {
            reportMissingAdapter()
            return
        }

        pendingCommand = false
        processRegistry.cancelAll()
        terminateStream()
        ioQueue.sync {
            streamSession.begin(generation: streamGeneration)
            streamBuffer.removeAll(keepingCapacity: true)
            streamErrorBuffer.removeAll(keepingCapacity: true)
        }
        snapshot = nil
        connection = "正在连接"
        error = nil

        let process = Process()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [paths.script.path, paths.framework.path,
                             "stream", "--micros", "--debounce=100"]
        process.standardOutput = output
        process.standardError = errors
        streamProcess = process
        streamOutput = output
        streamError = errors

        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.ioQueue.async { self?.receiveStreamData(data, generation: streamGeneration) }
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.ioQueue.async {
                guard let self = self,
                      self.streamSession.activeGeneration == streamGeneration,
                      self.streamErrorBuffer.count < 4096 else { return }
                self.streamErrorBuffer.append(data.prefix(4096 - self.streamErrorBuffer.count))
            }
        }
        process.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async { self?.streamEnded(ended, generation: streamGeneration) }
        }

        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            errors.fileHandleForReading.readabilityHandler = nil
            streamProcess = nil
            streamOutput = nil
            streamError = nil
            connection = "媒体适配器不可用"
            self.error = "无法启动媒体适配器：\(error.localizedDescription)"
        }
    }

    private func receiveStreamData(_ data: Data, generation streamGeneration: Int) {
        dispatchPrecondition(condition: .onQueue(ioQueue))
        guard streamSession.activeGeneration == streamGeneration else { return }
        streamBuffer.append(data)
        if streamBuffer.count > maximumLineBytes && !streamBuffer.contains(0x0A) {
            streamBuffer.removeAll(keepingCapacity: false)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.generation == streamGeneration else { return }
                self.error = "播放器返回的单条媒体状态过大，已忽略。"
            }
            return
        }

        while let newline = streamBuffer.firstIndex(of: 0x0A) {
            var line = Data(streamBuffer[..<newline])
            streamBuffer.removeSubrange(...newline)
            if line.last == 0x0D { line.removeLast() }
            guard !line.isEmpty else { continue }
            guard line.count <= maximumLineBytes else {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.generation == streamGeneration else { return }
                    self.error = "播放器返回的单条媒体状态过大，已忽略。"
                }
                continue
            }
            let accepted = streamSession.consume(line, generation: streamGeneration)
            let current = streamSession.snapshot
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.generation == streamGeneration else { return }
                if accepted {
                    self.snapshot = current
                    self.connection = "已连接"
                    self.error = nil
                } else if self.error == nil {
                    self.error = "已忽略一条无法识别的媒体状态。"
                }
            }
        }
    }

    private func streamEnded(_ process: Process, generation streamGeneration: Int) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard generation == streamGeneration, streamProcess === process else { return }
        generation += 1
        let restartGeneration = generation
        pendingCommand = false
        processRegistry.cancelAll()
        streamOutput?.fileHandleForReading.readabilityHandler = nil
        streamError?.fileHandleForReading.readabilityHandler = nil
        let stderr = ioQueue.sync { () -> Data in
            streamSession.end(generation: streamGeneration)
            streamBuffer.removeAll(keepingCapacity: true)
            let data = streamErrorBuffer
            streamErrorBuffer.removeAll(keepingCapacity: true)
            return data
        }
        streamProcess = nil
        streamOutput = nil
        streamError = nil
        snapshot = nil
        guard shouldRun else { return }

        if process.terminationStatus == 0, automaticRestarts < 1 {
            automaticRestarts += 1
            connection = "正在重新连接"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self = self, self.shouldRun, self.generation == restartGeneration else { return }
                self.launchStream(generation: restartGeneration)
            }
            return
        }
        connection = "媒体适配器已断开"
        let detail = String(data: stderr.prefix(4096), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        error = detail?.isEmpty == false ? "媒体适配器已停止：\(detail!)" : "媒体适配器已停止，请手动刷新重试。"
    }

    private func terminateStream() {
        dispatchPrecondition(condition: .onQueue(.main))
        streamOutput?.fileHandleForReading.readabilityHandler = nil
        streamError?.fileHandleForReading.readabilityHandler = nil
        streamProcess?.terminationHandler = nil
        guard let process = streamProcess else {
            streamOutput = nil
            streamError = nil
            return
        }
        streamProcess = nil
        streamOutput = nil
        streamError = nil
        if process.isRunning {
            process.terminate()
            let pid = process.processIdentifier
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                if process.isRunning { Darwin.kill(pid, SIGKILL) }
            }
        }
    }

    private enum AdapterResult {
        case success(Data)
        case failure(String)
    }

    private func runAdapter(paths: AdapterPaths, arguments: [String], timeout: TimeInterval,
                            completion: @escaping (AdapterResult) -> Void) {
        let launchEpoch = processRegistry.captureEpoch()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let process = Process()
            let output = Pipe()
            let errors = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            process.arguments = [paths.script.path, paths.framework.path] + arguments
            process.standardOutput = output
            process.standardError = errors

            do {
                guard try self.processRegistry.launch(process, epoch: launchEpoch) else {
                    DispatchQueue.main.async { completion(.failure("媒体操作已取消。")) }
                    return
                }
            } catch {
                self.processRegistry.remove(process)
                DispatchQueue.main.async { completion(.failure("无法运行媒体操作：\(error.localizedDescription)")) }
                return
            }

            let readGroup = DispatchGroup()
            let readQueue = DispatchQueue(label: "com.hiddenisland.media-command-output", attributes: .concurrent)
            var stdout = Data()
            var stderr = Data()
            readGroup.enter()
            readQueue.async {
                stdout = Self.readBounded(output.fileHandleForReading, limit: self.maximumLineBytes)
                readGroup.leave()
            }
            readGroup.enter()
            readQueue.async {
                stderr = Self.readBounded(errors.fileHandleForReading, limit: 4096)
                readGroup.leave()
            }

            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning && Date() < deadline { usleep(20_000) }
            let timedOut = process.isRunning
            if timedOut { Darwin.kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            readGroup.wait()
            self.processRegistry.remove(process)

            let result: AdapterResult
            if timedOut {
                result = .failure("媒体操作超时，请重试。")
            } else if process.terminationStatus != 0 {
                let detail = String(data: stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                result = .failure(detail?.isEmpty == false ? "媒体操作失败：\(detail!)" : "媒体操作失败。")
            } else {
                result = .success(stdout)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private static func readBounded(_ handle: FileHandle, limit: Int) -> Data {
        var result = Data()
        while true {
            let chunk = handle.readData(ofLength: 64 * 1024)
            if chunk.isEmpty { break }
            if result.count < limit {
                result.append(chunk.prefix(limit - result.count))
            }
        }
        return result
    }

    private func resolveAdapterPaths() -> AdapterPaths? {
        var directories: [URL] = []
        if let resources = Bundle.main.resourceURL {
            directories.append(resources.appendingPathComponent("MediaRemoteAdapter", isDirectory: true))
            directories.append(resources)
        }
        directories.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/media", isDirectory: true))
        let sourceRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        directories.append(sourceRoot.appendingPathComponent(".build/media", isDirectory: true))

        for directory in directories {
            let script = directory.appendingPathComponent("mediaremote-adapter.pl")
            let framework = directory.appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true)
            let executable = framework.appendingPathComponent("MediaRemoteAdapter")
            if FileManager.default.isReadableFile(atPath: script.path),
               FileManager.default.fileExists(atPath: executable.path) {
                return AdapterPaths(script: script.standardizedFileURL,
                                    framework: framework.standardizedFileURL)
            }
        }
        return nil
    }

    private func reportMissingAdapter() {
        dispatchPrecondition(condition: .onQueue(.main))
        connection = "媒体适配器不可用"
        snapshot = nil
        error = "媒体适配器未安装，请重新构建完整应用。"
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() }
        else { DispatchQueue.main.async(execute: work) }
    }
}
