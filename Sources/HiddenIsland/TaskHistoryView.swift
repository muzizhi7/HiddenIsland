import AppKit
import SwiftUI
import IslandCore

private enum HistoryFilter: String, CaseIterable {
    case all = "全部", attention = "待处理", completed = "已结束"
    func includes(_ task: TaskRecord) -> Bool {
        switch self {
        case .all: return true
        case .attention: return task.status == .waiting || task.status == .failed || task.status == .unknown
        case .completed: return task.status.isTerminal
        }
    }
}

struct TaskHistoryView: View {
    @ObservedObject var model: AppModel
    @State private var search = ""
    @State private var filter = HistoryFilter.all
    @State private var confirmClear = false

    private var tasks: [TaskRecord] {
        let source = model.showRecentTasks ? model.history.entries : model.visibleTasks
        return source.filter { task in
            filter.includes(task) && (!model.showRecentTasks || search.isEmpty ||
                [task.project, AppSource.find(task.appId).name, task.sessionId, task.statusText].joined(separator: " ").localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("任务视图", selection: $model.showRecentTasks) {
                    Text("当前").tag(false)
                    Text("最近").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 132)
                Spacer(minLength: 0)
                Menu {
                    Picker("筛选", selection: $filter) {
                        ForEach(HistoryFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Image(systemName: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill").frame(width: 25, height: 25)
                }.menuStyle(.borderlessButton).fixedSize().help("筛选任务").accessibilityLabel("筛选任务")
                if model.showRecentTasks {
                    Button { confirmClear = true } label: { Image(systemName: "trash").frame(width: 25, height: 25) }
                        .disabled(model.history.entries.isEmpty).help("清空近期记录")
                }
            }.padding(.horizontal, 14).frame(height: 38)
            if model.showRecentTasks {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                    TextField("搜索任务", text: $search).textFieldStyle(.plain).font(.system(size: 11))
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }.help("清空搜索")
                    }
                }.padding(.horizontal, 14).frame(height: 28)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(tasks, id: \.historyKey) { task in
                        taskRow(task)
                        Divider().padding(.leading, 46)
                    }
                    if tasks.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: model.showRecentTasks ? "clock.arrow.circlepath" : "checkmark.circle").font(.system(size: 22, weight: .light))
                            Text(search.isEmpty && filter == .all ? (model.showRecentTasks ? "暂无近期记录" : "暂无任务") : "没有匹配的任务").font(.system(size: 11))
                        }.foregroundColor(.secondary).frame(maxWidth: .infinity).padding(.vertical, 26)
                    }
                }
            }
            HStack(spacing: 5) {
                Circle().fill(model.preview && !model.showRecentTasks ? .yellow : .mint).frame(width: 4, height: 4)
                Text(model.showRecentTasks ? (model.recordHistory ? "最近 7 天 · \(tasks.count) 条" : "记录已暂停 · \(tasks.count) 条") : "当前 \(tasks.count) 个任务")
                Spacer()
                if model.preview && !model.showRecentTasks { Button("结束预览") { model.stopPreview() } }
            }.font(.system(size: 9)).foregroundColor(.secondary).padding(.horizontal, 14).frame(height: 24)
            if let error = model.actionError ?? model.history.error {
                Text(error).font(.system(size: 10)).foregroundColor(.yellow).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 8)
            }
        }.buttonStyle(.plain)
            .confirmationDialog("清空近期任务记录？", isPresented: $confirmClear) {
                Button("清空记录", role: .destructive) { model.history.clear() }
                Button("取消", role: .cancel) {}
            }
    }

    private func taskRow(_ task: TaskRecord) -> some View {
        HStack(spacing: 9) {
            SourceIcon(source: AppSource.find(task.appId), size: 24)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Text(task.project.isEmpty ? AppSource.find(task.appId).name : task.project)
                        .font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if model.showRecentTasks {
                        Text(Date(timeIntervalSince1970: task.updatedAt), format: .dateTime.hour().minute())
                            .font(.system(size: 9, design: .monospaced)).foregroundColor(.secondary)
                    }
                }
                HStack(spacing: 4) {
                    Image(systemName: task.symbol).foregroundColor(task.color)
                    Text(task.statusText).foregroundColor(task.color)
                    Text(AppSource.find(task.appId).name).foregroundColor(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    if !model.showRecentTasks {
                        TimelineView(.animation(minimumInterval: 1, paused: task.status != .running)) { context in
                            Text(task.elapsed(at: context.date.timeIntervalSince1970)).monospacedDigit()
                        }.foregroundColor(.secondary)
                    }
                }.font(.system(size: 9))
            }.frame(maxWidth: .infinity)
            Button { model.openTask(task) } label: { Image(systemName: "arrow.up.forward").frame(width: 24, height: 30) }
                .help(task.appId == "codex" && TaskNavigation.codexThreadURL(sessionID: task.sessionId) != nil ? "打开 Codex 会话" : "返回 \(AppSource.find(task.appId).name)")
                .accessibilityLabel("打开任务：\(task.project.isEmpty ? task.sessionId : task.project)")
            Menu {
                if let directory = task.workingDirectory {
                    Button { model.revealTaskPath(directory) } label: { Label("在 Finder 显示项目", systemImage: "folder") }
                }
                if let paths = task.resultPaths, !paths.isEmpty {
                    Menu("结果文件") {
                        ForEach(paths, id: \.self) { path in
                            Menu(URL(fileURLWithPath: path).lastPathComponent) {
                                Button { model.openTaskPath(path) } label: { Label("打开", systemImage: "arrow.up.forward") }
                                Button { model.revealTaskPath(path) } label: { Label("在 Finder 中显示", systemImage: "folder") }
                            }
                        }
                    }
                }
                Button { model.copySession(task) } label: { Label("复制会话 ID", systemImage: "doc.on.doc") }
                if model.showRecentTasks || task.status != .running && task.status != .waiting {
                    Divider()
                    Button(role: .destructive) {
                        if model.showRecentTasks { model.history.remove(task) } else { model.dismiss(task) }
                    } label: { Label("移除记录", systemImage: "xmark.circle") }
                }
            } label: { Image(systemName: "ellipsis").frame(width: 20, height: 30) }
                .menuStyle(.borderlessButton).fixedSize().help("任务操作").accessibilityLabel("任务操作：\(task.project)")
        }.padding(.horizontal, 14).frame(height: 60)
    }
}

private extension TaskRecord {
    var historyKey: String { TaskHistoryStore.historyID(for: self) }
}
