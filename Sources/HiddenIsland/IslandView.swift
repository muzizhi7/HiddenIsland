import SwiftUI
import IslandCore

extension TaskRecord {
    var statusText: String {
        switch status {
        case .waiting: return "等待确认"
        case .completed: return appId == "terminal" ? "已完成" : "本轮已结束"
        case .failed: return "任务出错"
        case .cancelled: return "已中止"
        case .unknown: return "状态未更新"
        case .running:
            return ["reading": "读取文件", "writing": "修改文件", "running": "执行中", "searching": "搜索中", "compacting": "整理上下文", "thinking": "思考中"][phase] ?? "执行中"
        }
    }
    var color: Color {
        switch status {
        case .waiting: return .yellow
        case .failed: return .red
        case .completed: return .green
        case .cancelled, .unknown: return .gray
        case .running: return .cyan
        }
    }
    var symbol: String {
        switch status {
        case .waiting: return "hand.raised.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .cancelled: return "stop.circle"
        case .unknown: return "questionmark.circle"
        case .running: return "circle.dotted"
        }
    }
    func elapsed(at now: Double) -> String {
        let seconds = max(0, Int((status.isTerminal ? updatedAt : now) - startedAt))
        if seconds >= 3600 { return "\(seconds / 3600)h \(seconds % 3600 / 60)m" }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

struct IslandView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var scene: IslandScene
    var onSettings: () -> Void
    var onHover: (Bool) -> Void

    var body: some View {
        // AppKit rounds animated window frames; paint the actual host bounds.
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Color.black
                if let placement = scene.placement {
                    IslandSurfaceView(model: model, placement: placement, quickControls: scene.quickControls)
                        .offset(x: placement.frame.minX - scene.frame.minX)
                    if scene.expansion > 0 {
                        expandedView
                            .frame(width: min(360, geometry.size.width), height: model.detailHeight, alignment: .top)
                            .offset(x: max(0, (geometry.size.width - 360) / 2), y: placement.frame.height)
                            .opacity(Double(scene.expansion))
                            .allowsHitTesting(model.expanded)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .foregroundColor(.white)
        .clipShape(IslandSurfaceShape())
        .contentShape(IslandSurfaceShape())
        .onHover(perform: onHover)
        .onDrop(of: ["public.file-url"], delegate: IslandFileDrop(model: model))
        .environment(\.colorScheme, .dark)
    }

    private var expandedView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ForEach(model.availableSections, id: \.self) { sectionButton($0) }
                Spacer()
                if model.preview { Text("预览").font(.system(size: 9)).foregroundColor(.yellow) }
                Button(action: onSettings) { Image(systemName: "gearshape").frame(width: 22, height: 22) }.help("打开设置")
                Button { model.expanded = false } label: { Image(systemName: "chevron.up").frame(width: 22, height: 22) }.help("收起")
            }.buttonStyle(.plain).padding(.horizontal, 14).frame(height: 36)
            Divider().overlay(Color.white.opacity(0.08))
            switch model.detailSection {
            case .music: MusicView(model: model)
            case .tasks: TaskHistoryView(model: model)
            case .files: ShelfView(store: model.shelf)
            case .timer: CountdownView(store: model.countdown)
            }
            if model.detailSection != .tasks, let error = model.actionError {
                Text(error).font(.system(size: 10)).foregroundColor(.yellow).lineLimit(2).padding(.horizontal, 14).padding(.bottom, 6)
            }
        }
    }

    private func sectionButton(_ section: IslandDetailSection) -> some View {
        Button { model.detailSection = section; model.actionError = nil } label: {
            Image(systemName: section.symbol).font(.system(size: 13, weight: .medium))
                .foregroundColor(model.detailSection == section ? .white : .secondary)
                .frame(width: 26, height: 35)
                .overlay(alignment: .bottom) { if model.detailSection == section { Rectangle().fill(Color.mint).frame(height: 2) } }
        }.help(section.title).accessibilityLabel(section.title + "页")
    }
}

struct IslandSurfaceView: View {
    @ObservedObject var model: AppModel
    let placement: IslandPlacement
    let quickControls: Bool

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(model.compactSections, id: \.self) { section in
                    if section == .tasks && !model.displayedTasks.isEmpty {
                        IslandWingView(model: model, isLeft: true, limit: model.compactSections.count == 1 ? 3 : 1)
                    } else {
                        Button { model.openDetail(section) } label: {
                            Group {
                                if section == .music, let music = model.displayedMusic { MediaArtwork(snapshot: music, size: 18) }
                                else if section == .timer { CountdownCompactView(store: model.countdown) }
                                else {
                                    Image(systemName: section.symbol).font(.system(size: 14))
                                        .overlay(alignment: .bottomTrailing) {
                                            if section == .files && !model.shelf.items.isEmpty {
                                                Text("\(model.shelf.items.count)").font(.system(size: 8, weight: .semibold)).padding(1).background(Color.black).offset(x: 5, y: 5)
                                            }
                                        }
                                }
                            }.frame(width: model.compact ? 28 : 36, height: placement.frame.height)
                        }.help(section == .music ? (model.displayedMusic?.title ?? "音乐") : section.title)
                            .accessibilityLabel("打开" + section.title)
                    }
                }
            }.frame(width: placement.left.width)
            Color.clear.frame(width: placement.notch.width).allowsHitTesting(false).accessibilityHidden(true)
            Group {
                if let music = model.displayedMusic {
                    MediaTransport(model: model, snapshot: music, compact: true, quickControls: quickControls)
                } else if !model.displayedTasks.isEmpty { IslandWingView(model: model, isLeft: false, limit: 3) }
                else {
                    Button { model.toggleDetail() } label: {
                        Image(systemName: model.expanded ? "chevron.up" : "chevron.down").font(.system(size: 10)).frame(width: model.compact ? 28 : 36, height: placement.frame.height)
                    }.help(model.expanded ? "收起" : "展开")
                }
            }.frame(width: placement.right.width)
        }
        .frame(width: placement.frame.width, height: placement.frame.height)
        .buttonStyle(.plain)
        .environment(\.colorScheme, .dark)
    }
}

private struct IslandWingView: View {
    @ObservedObject var model: AppModel
    let isLeft: Bool
    let limit: Int

    var body: some View {
        Button { model.openDetail(.tasks) } label: {
            Group {
                if isLeft {
                    HStack(spacing: model.compact ? 12 : 20) {
                        ForEach(Array(model.islandTasks.prefix(limit))) { task in
                            SourceIcon(source: AppSource.find(task.appId), size: 16)
                                .overlay(alignment: .bottomTrailing) {
                                    if limit == 1 && model.islandTasks.count > 1 {
                                        Text("\(model.islandTasks.count)").font(.system(size: 8, weight: .bold)).foregroundColor(.white).padding(1).background(Color.black).cornerRadius(2)
                                    } else { Circle().fill(task.isDemo ? .yellow : task.color).frame(width: 4, height: 4) }
                                }
                        }
                    }
                } else if let task = model.visibleTasks.first {
                    if task.isDemo {
                        Image(systemName: "eye").font(.system(size: 12)).foregroundColor(.yellow)
                    } else if model.islandTasks.count > 3 {
                        Text("+\(model.islandTasks.count - 3)").font(.system(size: 10, weight: .medium)).foregroundColor(task.color)
                    } else if let progress = task.progress {
                        ZStack {
                            Circle().stroke(Color.white.opacity(0.2), lineWidth: 2)
                            Circle().trim(from: 0, to: progress).stroke(task.color, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                        }.frame(width: 13, height: 13)
                    } else if task.status == .running {
                        ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 16, height: 16)
                    } else {
                        Image(systemName: task.symbol).font(.system(size: 12)).foregroundColor(task.color)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isLeft ? "上岛 App：" + model.islandTasks.map { AppSource.find($0.appId).name }.joined(separator: "、") : "任务状态")
        .help(model.visibleTasks.first.map { ($0.isDemo ? "外观预览 · " : "") + $0.statusText + " · 点击查看任务" } ?? "查看任务")
    }
}

private struct IslandSurfaceShape: Shape {
    func path(in rect: CGRect) -> Path {
        let radius: CGFloat = min(7, rect.height / 2)
        return Path { path in
            path.move(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: rect.width, y: 0))
            path.addLine(to: CGPoint(x: rect.width, y: rect.height - radius))
            path.addQuadCurve(to: CGPoint(x: rect.width - radius, y: rect.height), control: CGPoint(x: rect.width, y: rect.height))
            path.addLine(to: CGPoint(x: radius, y: rect.height))
            path.addQuadCurve(to: CGPoint(x: 0, y: rect.height - radius), control: CGPoint(x: 0, y: rect.height))
            path.closeSubpath()
        }
    }
}

struct TaskRow: View {
    let task: TaskRecord
    let open: () -> Void
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            SourceIcon(source: AppSource.find(task.appId), size: 26)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(AppSource.find(task.appId).name).font(.system(size: 12, weight: .medium))
                    if task.isDemo { Text("预览").font(.system(size: 9)).foregroundColor(.yellow) }
                    Spacer()
                    TimelineView(.animation(minimumInterval: 1, paused: task.status.isTerminal)) { context in
                        Text(task.elapsed(at: context.date.timeIntervalSince1970)).font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                    }
                }
                HStack(spacing: 5) {
                    Image(systemName: task.symbol).foregroundColor(task.color)
                    Text(task.statusText).foregroundColor(task.color)
                    if !task.project.isEmpty { Text(task.project).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle) }
                }.font(.system(size: 10))
                if let progress = task.progress { ProgressView(value: progress).tint(task.color).frame(height: 3) }
            }
            Button(action: open) { Image(systemName: "arrow.up.forward").frame(width: 20, height: 24) }.help("返回 \(AppSource.find(task.appId).name)")
            if task.status != .running && task.status != .waiting || task.isDemo {
                Button(action: dismiss) { Image(systemName: "xmark").frame(width: 18, height: 24) }.help("移除显示")
            }
        }.buttonStyle(.plain).padding(.horizontal, 14).frame(height: 63)
    }
}
