import AppKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    static let islandFileDropAccepted = Notification.Name("IslandFileDropAccepted")
}

struct ShelfView: View {
    @ObservedObject var store: ShelfStore
    @State private var isDropTarget = false

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Label("文件暂存架", systemImage: "tray.full")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(store.items.count)/20")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                Button(action: chooseFiles) {
                    Image(systemName: "plus").frame(width: 24, height: 22)
                }
                .buttonStyle(.plain).help("添加文件或文件夹").accessibilityLabel("添加")
                Button { store.clear() } label: {
                    Image(systemName: "trash").frame(width: 24, height: 22)
                }
                .buttonStyle(.plain).help("清空暂存架").accessibilityLabel("清空")
                .disabled(store.items.isEmpty)
            }

            if store.items.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: isDropTarget ? "arrow.down.doc.fill" : "tray")
                        .font(.system(size: 22)).foregroundColor(isDropTarget ? .mint : .secondary)
                    Text(isDropTarget ? "松开以添加" : "拖入文件或文件夹")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                }
                .frame(width: 320, height: 116)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(store.items) { item in ShelfRow(store: store, item: item) }
                    }
                }
                .frame(width: 320)
                .frame(maxHeight: 156)
            }

            if let error = store.error {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundColor(.yellow)
                    Text(error).lineLimit(2).help(error)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 9)).foregroundColor(.secondary)
                .frame(width: 320, alignment: .topLeading)
                .frame(minHeight: 22, alignment: .topLeading)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(width: 348)
        .frame(maxHeight: 236, alignment: .top)
        .background(isDropTarget ? Color.mint.opacity(0.08) : Color.clear)
        .contentShape(Rectangle())
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTarget, perform: acceptDrop)
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "添加"
        panel.title = "添加文件"
        let interaction = AuxiliaryInteractionTracker.shared.begin()
        panel.begin { response in
            AuxiliaryInteractionTracker.shared.end(interaction)
            if response == .OK { store.add(urls: panel.urls) }
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        AuxiliaryInteractionTracker.shared.attach(interaction, to: panel)
    }

    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !AuxiliaryInteractionTracker.shared.isActive else { return false }
        let candidates = providers.filter { $0.canLoadObject(ofClass: NSURL.self) }
        guard !providers.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        var failedDecodes = providers.count - candidates.count
        for provider in candidates {
            group.enter()
            provider.loadObject(ofClass: NSURL.self) { object, error in
                defer { group.leave() }
                lock.lock()
                if error == nil, let url = object as? URL { urls.append(url) }
                else { failedDecodes += 1 }
                lock.unlock()
            }
        }
        group.notify(queue: .main) {
            let batch = ShelfDropBatch(urls: urls, failedDecodes: failedDecodes)
            if batch.hasAcceptedLocalURL {
                NotificationCenter.default.post(name: .islandFileDropAccepted, object: nil)
            }
            store.add(urls: batch.urls)
            store.reportError(batch.decodingError)
        }
        return true
    }
}

private struct ShelfRow: View {
    @ObservedObject var store: ShelfStore
    let item: ShelfItem

    private var resolvedURL: URL? { store.resolvedURL(for: item) }

    var body: some View {
        row(url: resolvedURL)
    }

    private func row(url: URL?) -> some View {
        HStack(spacing: 8) {
            if let url {
                ShelfDragSource(url: url, onAccepted: { store.remove(item) }) {
                    fileLabel(url: url)
                }
                .frame(width: 192, height: 38)
            } else {
                fileLabel(url: nil)
                    .frame(width: 192, height: 38)
            }
            action("eye", "快速预览", enabled: url != nil) { if let url { ShelfQuickLook.shared.show(url) } }
            action("folder", "在 Finder 中显示", enabled: url != nil) { if let url { reveal(url) } }
            action("square.and.arrow.up", "分享", enabled: url != nil) { if let url { ShelfSharing.shared.show(url) } }
            action("xmark", "移除", enabled: true) { store.remove(item) }
        }
        .padding(.horizontal, 6)
        .frame(width: 320, height: 38)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 5))
    }

    private func fileLabel(url: URL?) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: (url ?? item.url).path))
                .resizable().scaledToFit().frame(width: 24, height: 24)
                .opacity(url == nil ? 0.45 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(url.map(typeDescription) ?? "文件已失效")
                    .font(.system(size: 9)).foregroundColor(url == nil ? .yellow : .secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .environment(\.colorScheme, .dark)
    }

    private func action(_ symbol: String, _ label: String, enabled: Bool,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Image(systemName: symbol).frame(width: 21, height: 24) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label).disabled(!enabled)
    }

    private func typeDescription(_ url: URL) -> String {
        (try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey]).localizedTypeDescription) ?? "本地项目"
    }

    private func reveal(_ url: URL) {
        _ = url.startAccessingSecurityScopedResource()
        NSWorkspace.shared.activateFileViewerSelecting([url])
        url.stopAccessingSecurityScopedResource()
    }
}

private final class ShelfQuickLook: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate, NSWindowDelegate {
    static let shared = ShelfQuickLook()
    private var url: URL?
    private var accessing = false
    private var interaction: UUID?

    func show(_ url: URL) {
        finishPreview()
        self.url = url
        accessing = url.startAccessingSecurityScopedResource()
        guard let panel = QLPreviewPanel.shared() else { closeAccess(); return }
        panel.dataSource = self
        panel.delegate = self
        let token = AuxiliaryInteractionTracker.shared.begin { [weak self] in self?.closeAccess() }
        interaction = token
        panel.makeKeyAndOrderFront(nil)
        panel.reloadData()
        AuxiliaryInteractionTracker.shared.attach(token, to: panel)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { url == nil ? 0 : 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        url as NSURL?
    }

    func windowWillClose(_ notification: Notification) { finishPreview() }

    private func finishPreview() {
        if let token = interaction {
            interaction = nil
            AuxiliaryInteractionTracker.shared.end(token)
        }
        closeAccess()
    }

    private func closeAccess() {
        if accessing { url?.stopAccessingSecurityScopedResource() }
        accessing = false
        url = nil
    }
}

private final class ShelfSharing: NSObject, NSSharingServicePickerDelegate {
    static let shared = ShelfSharing()
    private var url: URL?
    private var accessing = false
    private var interaction: UUID?

    func show(_ url: URL) {
        guard let anchor = NSApp.keyWindow?.contentView else { return }
        finishSharing()
        self.url = url
        accessing = url.startAccessingSecurityScopedResource()
        let picker = NSSharingServicePicker(items: [url])
        picker.delegate = self
        interaction = AuxiliaryInteractionTracker.shared.begin()
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker,
                              didChoose service: NSSharingService?) {
        finishSharing()
    }

    private func finishSharing() {
        if let token = interaction {
            interaction = nil
            AuxiliaryInteractionTracker.shared.end(token)
        }
        closeAccess()
    }

    private func closeAccess() {
        if accessing { url?.stopAccessingSecurityScopedResource() }
        accessing = false
        url = nil
    }
}
