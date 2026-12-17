import SwiftUI
import AppKit

private enum SettingsPage: String, CaseIterable {
    case appearance = "外观与显示", music = "音乐", files = "文件暂存", timer = "倒计时", apps = "应用接入", tasks = "任务动态", general = "通用"
    var symbol: String {
        switch self {
        case .appearance: return "menubar.rectangle"
        case .music: return "music.note"
        case .files: return "tray"
        case .timer: return "timer"
        case .apps: return "square.grid.2x2"
        case .tasks: return "waveform.path"
        case .general: return "slider.horizontal.3"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var page: SettingsPage = .appearance
    @State private var search = ""
    private let accent = Color(red: 0.43, green: 0.86, blue: 0.77)

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(page.rawValue).font(.system(size: 24, weight: .semibold))
                        Text(subtitle).font(.system(size: 12)).foregroundColor(.secondary)
                    }
                    Spacer()
                    if page == .apps {
                        Button { model.refreshIntegrations() } label: { Image(systemName: "arrow.clockwise").frame(width: 28, height: 28) }.help("刷新接入状态")
                    }
                }.padding(.horizontal, 30).padding(.top, 28).padding(.bottom, 22)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        switch page {
                        case .appearance: appearance
                        case .music: music
                        case .files: files
                        case .timer: countdown
                        case .apps: apps
                        case .tasks: tasks
                        case .general: general
                        }
                    }.padding(.horizontal, 30).padding(.vertical, 24).frame(maxWidth: .infinity, alignment: .leading)
                }
                if let message = model.message {
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: "info.circle").foregroundColor(accent)
                        Text(message).font(.system(size: 11)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button { model.message = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("关闭提示")
                    }.padding(14).background(Color.white.opacity(0.045))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 780, minHeight: 570)
        .background(Color(red: 0.09, green: 0.095, blue: 0.10))
        .foregroundColor(.white)
        .tint(accent)
        .environment(\.colorScheme, .dark)
    }

    private var subtitle: String {
        switch page {
        case .appearance: return NSScreen.screens.contains { $0.safeAreaInsets.top > 0 } ? "内置显示器 · 刘海屏" : "当前显示器 · 无物理刘海"
        case .music: return model.showMusic ? model.media.connection : "音乐显示已关闭"
        case .files: return "\(model.shelf.items.count) / 20 · 本机引用"
        case .timer: return model.showCountdown ? "本机计时" : "计时已关闭"
        case .apps: return "\(AppSource.all.count) 个接入来源 · \(model.connectedCount) 个已收到事件"
        case .tasks: return "\(model.activeCount) 个进行中 · 本机"
        case .general: return "隐岛 0.3.2 · 本地运行"
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "menubar.rectangle").font(.system(size: 24, weight: .light)).foregroundColor(accent)
                Text("隐岛").font(.system(size: 26, weight: .semibold))
            }.padding(.top, 31).padding(.bottom, 8)
            Text("HIDDEN ISLAND").font(.system(size: 9, weight: .medium)).foregroundColor(.secondary).padding(.bottom, 34)
            ForEach(SettingsPage.allCases, id: \.self) { item in
                Button { page = item } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol).frame(width: 17)
                        Text(item.rawValue).font(.system(size: 12, weight: page == item ? .semibold : .regular)).lineLimit(1).fixedSize()
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 10).frame(height: 38)
                        .background(page == item ? Color.white.opacity(0.07) : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .foregroundColor(page == item ? accent : Color.white.opacity(0.65))
                }.buttonStyle(.plain).padding(.bottom, 4)
            }
            Spacer()
            HStack(spacing: 7) {
                Circle().fill(model.showTasks ? accent : .gray).frame(width: 6, height: 6)
                Text(model.showTasks ? "任务显示已开启" : "任务显示已暂停").font(.system(size: 10)).foregroundColor(.secondary)
            }.padding(.bottom, 17)
            Button { NSApplication.shared.terminate(nil) } label: {
                Label("退出隐岛", systemImage: "power").font(.system(size: 11)).foregroundColor(.secondary)
            }.buttonStyle(.plain).padding(.bottom, 23)
        }.padding(.horizontal, 16).frame(width: 174).background(Color.black.opacity(0.17))
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 0) {
            screenPreview
            HStack {
                Text("外观预览").font(.system(size: 10)).foregroundColor(.secondary)
                Spacer()
                Button {
                    if model.preview { model.stopPreview() } else { model.startPreview() }
                } label: { Label(model.preview ? "结束预览" : "预览 App 上岛", systemImage: model.preview ? "stop" : "play") }
                .font(.system(size: 11))
            }.padding(.top, 12).padding(.bottom, 24)
            settingToggle("任务 App 上岛", icon: "waveform.path", value: $model.showTasks)
            settingToggle("音乐上岛", icon: "music.note", value: $model.showMusic)
            settingToggle("文件暂存", icon: "tray", value: $model.showShelf)
            settingToggle("倒计时", icon: "timer", value: $model.showCountdown)
            HStack(spacing: 11) {
                Image(systemName: "arrow.left.and.right").foregroundColor(.secondary).frame(width: 20)
                Text("岛面大小").font(.system(size: 12))
                Spacer()
                Picker("岛面大小", selection: $model.compact) {
                    Text("最小").tag(true)
                    Text("标准").tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 160)
            }.frame(height: 56)
            Divider()
            settingToggle("完成后短暂提示", icon: "checkmark.circle", value: $model.showCompleted)
            settingToggle("全屏应用内显示", icon: "arrow.up.left.and.arrow.down.right", value: $model.showInFullscreen)
        }
    }

    private var music: some View {
        VStack(alignment: .leading, spacing: 0) {
            settingToggle("音乐上岛", icon: "music.note", value: $model.showMusic)
            settingToggle("悬停显示切歌", icon: "backward.end", value: $model.hoverMusicControls)
            HStack {
                Label("播放器", systemImage: "airplayaudio").font(.system(size: 12))
                Spacer()
                Text("自动识别").font(.system(size: 12)).foregroundColor(.secondary)
                Button { model.media.refresh() } label: { Image(systemName: "arrow.clockwise").frame(width: 25, height: 25) }
                    .disabled(!model.showMusic).help("刷新播放器")
            }.frame(height: 56)
            Divider()
            if let snapshot = model.media.snapshot, model.showMusic {
                HStack(spacing: 14) {
                    MediaArtwork(snapshot: snapshot, size: 48)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(snapshot.title.isEmpty ? playerName(snapshot.bundleID) : snapshot.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Text([snapshot.artist, playerName(snapshot.bundleID)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button { model.detailSection = .music; model.expanded = true } label: { Image(systemName: "rectangle.topthird.inset.filled").frame(width: 25, height: 25) }.help("展开音乐")
                    Button { model.media.openPlayer() } label: { Image(systemName: "arrow.up.forward").frame(width: 25, height: 25) }.help("打开播放器")
                }.padding(.vertical, 24)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "music.note").foregroundColor(.secondary)
                    Text(model.showMusic ? (model.media.connection == "已连接" ? "暂无播放内容" : model.media.connection) : "音乐显示已关闭").font(.system(size: 12)).foregroundColor(.secondary)
                    Spacer()
                }.padding(.vertical, 28)
            }
            if let error = model.media.error, model.showMusic {
                Label(error, systemImage: "exclamationmark.circle").font(.system(size: 11)).foregroundColor(.yellow).fixedSize(horizontal: false, vertical: true).padding(.bottom, 18)
            }
            Divider()
            HStack {
                Text("音乐与任务").font(.system(size: 12))
                Spacer()
                Button {
                    if model.previewMusic != nil { model.stopPreview() } else { model.startMusicPreview() }
                } label: { Label(model.previewMusic != nil ? "结束预览" : "外观预览", systemImage: model.previewMusic != nil ? "stop" : "play") }.font(.system(size: 11))
            }.frame(height: 56)
        }
    }

    private var screenPreview: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                Color(red: 0.18, green: 0.20, blue: 0.21)
                if let screen = NSScreen.screens.first, let url = NSWorkspace.shared.desktopImageURL(for: screen), let wallpaper = NSImage(contentsOf: url) {
                    Image(nsImage: wallpaper).resizable().scaledToFill().frame(width: geometry.size.width, height: 142).clipped()
                }
                Color.black.opacity(0.15)
                ZStack(alignment: .top) {
                        Rectangle().fill(Color.black.opacity(0.12)).frame(height: 32)
                        HStack(spacing: 10) {
                            Image(systemName: "apple.logo")
                            Text("Finder").fontWeight(.semibold)
                            Spacer()
                            Image(systemName: "wifi")
                            Image(systemName: "battery.100")
                            Text("16:42")
                        }.font(.system(size: 8)).foregroundColor(.white).padding(.horizontal, 12).frame(height: 30)
                        HStack(spacing: 0) {
                            if model.showTasks {
                                SourceIcon(source: AppSource.find("codex"), size: 16).frame(width: model.compact ? 32 : 40, height: 32)
                            }
                            Color.black.frame(width: 185, height: 32)
                            if model.showTasks {
                                Image(systemName: "circle.dotted").font(.system(size: 12)).foregroundColor(.cyan).frame(width: model.compact ? 28 : 36, height: 32)
                            }
                        }.background(Color.black).clipShape(RoundedRectangle(cornerRadius: 7)).offset(y: -2)
                }
                VStack { Spacer(); HStack { Image(systemName: "display"); Text("MacBook Pro") }.font(.system(size: 10)).foregroundColor(.white.opacity(0.6)).padding(.bottom, 14) }
            }.clipShape(RoundedRectangle(cornerRadius: 7))
        }.frame(height: 142)
    }

    private var apps: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("搜索应用", text: $search).textFieldStyle(.plain)
            }.padding(10).background(Color.white.opacity(0.045)).cornerRadius(6).padding(.bottom, 17)
            ForEach(AppSource.all.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.detail.localizedCaseInsensitiveContains(search) }) { source in
                sourceRow(source)
                Divider()
            }
        }
    }

    private func sourceRow(_ source: AppSource) -> some View {
        HStack(spacing: 11) {
            SourceIcon(source: source, size: 30)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(source.name).font(.system(size: 12, weight: .semibold))
                    if source.isPresent { Text("已检测到").font(.system(size: 9)).foregroundColor(accent) }
                }
                Text(source.detail).font(.system(size: 10)).foregroundColor(.secondary)
                if source.id != "terminal" {
                    Text(model.integrationStatus[source.id] ?? "检查中").font(.system(size: 10)).foregroundColor(model.lastSeen[source.id] != nil ? accent : .secondary).lineLimit(2)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if source.id == "terminal" {
                Button { copyTerminalCommand() } label: { Image(systemName: "doc.on.doc").frame(width: 27, height: 25) }.help("复制命令任务接入示例")
            } else if model.busy.contains(source.id) {
                ProgressView().controlSize(.small).frame(width: 57)
            } else {
                let installed = model.hookInstalled.contains(source.id)
                Button { model.configure(source, install: !installed) } label: {
                    Label(installed ? "移除" : "接入", systemImage: installed ? "minus.circle" : "link").font(.system(size: 10)).frame(width: 52)
                }.help(installed ? "移除隐岛添加的 hooks" : "配置本机任务事件接入")
            }
            Toggle("显示 \(source.name)", isOn: Binding(get: { model.enabledApps.contains(source.id) }, set: { model.toggle(source.id, enabled: $0) }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden().frame(width: 34)
        }.frame(minHeight: 75)
    }

    private var tasks: some View {
        VStack(alignment: .leading, spacing: 0) {
            settingToggle("保存近期任务", icon: "clock.arrow.circlepath", value: $model.recordHistory)
            HStack {
                Text("任务中心").font(.system(size: 12))
                Spacer()
                Button { model.presentDetail(.tasks) } label: { Image(systemName: "rectangle.topthird.inset.filled").frame(width: 28, height: 25) }.help("展开顶部任务")
            }.frame(height: 44)
            TaskHistoryView(model: model).frame(height: 340)
        }
    }

    private var files: some View {
        VStack(spacing: 0) {
            settingToggle("文件暂存", icon: "tray", value: $model.showShelf)
            if model.showShelf {
                HStack {
                    Text("暂存架").font(.system(size: 12))
                    Spacer()
                    Button { model.presentDetail(.files) } label: { Image(systemName: "rectangle.topthird.inset.filled").frame(width: 28, height: 25) }.help("展开文件暂存")
                }.frame(height: 44)
                ShelfView(store: model.shelf).frame(height: 340)
            } else { Text("文件暂存已关闭").font(.system(size: 12)).foregroundColor(.secondary).padding(.vertical, 30) }
        }
    }

    private var countdown: some View {
        VStack(spacing: 0) {
            settingToggle("倒计时", icon: "timer", value: $model.showCountdown)
            if model.showCountdown {
                settingToggle("结束提示音", icon: "speaker.wave.2", value: Binding(get: { model.countdown.soundEnabled }, set: { model.countdown.soundEnabled = $0 }))
                HStack {
                    Text("计时器").font(.system(size: 12))
                    Spacer()
                    Button { model.presentDetail(.timer) } label: { Image(systemName: "rectangle.topthird.inset.filled").frame(width: 28, height: 25) }.help("展开倒计时")
                }.frame(height: 44)
                CountdownView(store: model.countdown).frame(height: 260)
            } else { Text("计时已关闭").font(.system(size: 12)).foregroundColor(.secondary).padding(.vertical, 30) }
        }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 0) {
            settingToggle("登录时启动", icon: "power", value: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            HStack {
                Label("事件数据", systemImage: "folder").font(.system(size: 12))
                Spacer()
                Button { NSWorkspace.shared.open(model.dataDirectory) } label: { Image(systemName: "folder").frame(width: 28, height: 25) }.help("在 Finder 中打开")
            }.frame(height: 56)
            Divider()
            HStack {
                Label("接入文档", systemImage: "doc.text").font(.system(size: 12))
                Spacer()
                Button {
                    if let url = Bundle.main.resourceURL?.appendingPathComponent("integrations.md") { NSWorkspace.shared.open(url) }
                } label: { Image(systemName: "arrow.up.forward").frame(width: 28, height: 25) }.help("打开接入文档")
            }.frame(height: 56)
            Divider()
            HStack { Text("数据存储"); Spacer(); Text("仅本机").foregroundColor(.secondary) }.font(.system(size: 12)).frame(height: 56)
            Divider()
            HStack { Text("版本"); Spacer(); Text("0.3.2 · 本地测试版").foregroundColor(.secondary) }.font(.system(size: 12)).frame(height: 56)
        }
    }

    private func settingToggle(_ title: String, icon: String, value: Binding<Bool>) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Image(systemName: icon).foregroundColor(.secondary).frame(width: 20)
                Text(title).font(.system(size: 12))
                Spacer()
                Toggle(title, isOn: value).toggleStyle(.switch).controlSize(.small).labelsHidden()
            }.frame(height: 56)
            Divider()
        }
    }

    private func copyTerminalCommand() {
        guard let script = model.bridgeURL else { return }
        let quoted = "'" + script.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("/usr/bin/python3 \(quoted) run --title '构建任务' -- /usr/bin/true", forType: .string)
        model.message = "已复制命令任务接入示例。"
    }
}
