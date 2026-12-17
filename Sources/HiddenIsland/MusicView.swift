import AppKit
import SwiftUI
import IslandCore

private enum ArtworkImages {
    static let cache: NSCache<NSData, NSImage> = {
        let cache = NSCache<NSData, NSImage>()
        cache.countLimit = 8
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    static func image(for data: Data) -> NSImage? {
        let key = data as NSData
        if let image = cache.object(forKey: key) { return image }
        guard let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: key, cost: data.count)
        return image
    }
}

struct MediaArtwork: View {
    let snapshot: MediaSnapshot
    let size: CGFloat
    private var image: NSImage? {
        if let data = snapshot.artwork, let artwork = ArtworkImages.image(for: data) { return artwork }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: snapshot.bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    var body: some View {
        Group {
            if let image = image { Image(nsImage: image).resizable().scaledToFill() }
            else { Image(systemName: "music.note").resizable().scaledToFit().padding(size * 0.24).foregroundColor(.pink).background(Color.white.opacity(0.1)) }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size > 24 ? 6 : 3))
        .accessibilityHidden(true)
    }
}

struct MediaTransport: View {
    @ObservedObject var model: AppModel
    let snapshot: MediaSnapshot
    var compact = false
    var quickControls = true

    private var width: CGFloat { compact ? (model.compact ? 28 : 36) : 46 }
    private var pending: Bool { model.previewMusic == nil && model.media.pendingCommand }

    var body: some View {
        HStack(spacing: compact ? 0 : 18) {
            if quickControls { control("backward.end.fill", label: "上一首", enabled: snapshot.canSkipPrevious, command: .previous) }
            control(snapshot.isPlaying ? "pause.fill" : "play.fill", label: snapshot.isPlaying ? "暂停" : "播放", enabled: snapshot.canPlayPause, command: .playPause)
            if quickControls { control("forward.end.fill", label: "下一首", enabled: snapshot.canSkipNext, command: .next) }
        }.buttonStyle(.plain)
    }

    private func control(_ symbol: String, label: String, enabled: Bool, command: MediaCommand) -> some View {
        Button { model.musicCommand(command) } label: {
            Image(systemName: symbol).font(.system(size: compact ? 11 : 18, weight: .semibold))
                .frame(width: width, height: compact ? 28 : 34)
                .contentShape(Rectangle())
        }.disabled(!enabled || pending).opacity(enabled ? 1 : 0.3).help(label).accessibilityLabel(label)
    }
}

struct MusicView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Group {
            if let music = model.displayedMusic {
                VStack(spacing: 8) {
                    HStack(spacing: 12) {
                        MediaArtwork(snapshot: music, size: 48)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(music.title.isEmpty ? "正在播放" : music.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Text(music.artist.isEmpty ? playerName(music.bundleID) : music.artist).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Button { model.media.openPlayer() } label: {
                            Image(systemName: "arrow.up.forward").font(.system(size: 11)).frame(width: 24, height: 28)
                        }.buttonStyle(.plain).help("打开播放器").disabled(model.previewMusic != nil)
                    }
                    MediaProgress(model: model, snapshot: music)
                    MediaTransport(model: model, snapshot: music)
                    HStack(spacing: 5) {
                        Circle().fill(model.previewMusic != nil ? .yellow : (music.isPlaying ? .mint : .gray)).frame(width: 4, height: 4)
                        Text(model.previewMusic != nil ? "外观预览" : playerName(music.bundleID)).lineLimit(1)
                        Spacer()
                        if model.previewMusic != nil {
                            Button("结束预览") { model.stopPreview() }.buttonStyle(.plain)
                        } else if let error = model.media.error {
                            Image(systemName: "exclamationmark.circle").foregroundColor(.yellow)
                            Text(error).lineLimit(1).help(error).foregroundColor(.yellow)
                            Button { model.media.refresh() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain).help("重试连接")
                        }
                    }.font(.system(size: 9)).foregroundColor(.secondary)
                }.padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 10)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "music.note").font(.system(size: 24)).foregroundColor(.secondary)
                    Text(model.media.connection == "已连接" ? "暂无播放内容" : model.media.connection).font(.system(size: 12)).foregroundColor(.secondary)
                    Button { model.media.refresh() } label: { Image(systemName: "arrow.clockwise").frame(width: 28, height: 24) }.help("刷新播放器")
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct MediaProgress: View {
    @ObservedObject var model: AppModel
    let snapshot: MediaSnapshot
    @State private var seeking = false
    @State private var seekPosition: Double = 0
    @State private var seekTrack: String?
    @State private var seekingPreview = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !snapshot.isPlaying)) { context in
            let duration = snapshot.duration ?? 0
            let position = seeking ? seekPosition : snapshot.position(at: context.date.timeIntervalSince1970)
            VStack(spacing: 1) {
                if snapshot.canSeek && duration > 0 {
                    Slider(value: Binding(get: { min(duration, max(0, position)) }, set: { seekPosition = $0 }), in: 0...duration) { editing in
                        if editing {
                            seekPosition = snapshot.position(at: Date().timeIntervalSince1970)
                            seekTrack = trackKey(snapshot)
                            seekingPreview = model.previewMusic != nil
                        }
                        seeking = editing
                        if !editing {
                            if let current = model.displayedMusic, seekTrack == trackKey(current), seekingPreview == (model.previewMusic != nil) {
                                model.musicCommand(.seek(seekPosition))
                            }
                            seekTrack = nil
                        }
                    }.controlSize(.mini).tint(.mint).accessibilityLabel("播放进度")
                        .disabled(model.previewMusic == nil && model.media.pendingCommand)
                } else {
                    ProgressView(value: duration > 0 ? min(1, position / duration) : 0).tint(.mint).frame(height: 16)
                }
                HStack {
                    Text(time(position))
                    Spacer()
                    Text(duration > 0 ? "-" + time(max(0, duration - position)) : "--:--")
                }.font(.system(size: 9, design: .monospaced)).foregroundColor(.secondary)
            }
        }.onChange(of: trackKey(snapshot)) { _ in seeking = false; seekTrack = nil }
            .onChange(of: model.previewMusic != nil) { _ in seeking = false; seekTrack = nil }
    }

    private func trackKey(_ snapshot: MediaSnapshot) -> String {
        [snapshot.bundleID, snapshot.title, snapshot.artist, snapshot.album].joined(separator: "\u{0}")
    }

    private func time(_ value: Double) -> String {
        guard value.isFinite else { return "0:00" }
        let seconds = Int(min(359999, max(0, value)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private var playerNames: [String: String] = [:]

func playerName(_ bundleID: String) -> String {
    if let name = playerNames[bundleID] { return name }
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return "媒体播放器" }
    let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    playerNames[bundleID] = name
    return name
}
