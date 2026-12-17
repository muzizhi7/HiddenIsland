import AppKit
import SwiftUI
import Combine
import IslandCore

private final class TaskPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // AppKit otherwise moves borderless windows below the menu-bar safe area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { NotificationCenter.default.post(name: .init("IslandCollapse"), object: nil) }
        else { super.keyDown(with: event) }
    }
}

final class OverlayController {
    let model: AppModel
    var onSettings: () -> Void = {}
    private var appsPanel: TaskPanel?
    private var statusPanel: TaskPanel?
    private var detailPanel: TaskPanel?
    private var subscriptions: Set<AnyCancellable> = []
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var wasExpanded = false
    private var schedulePending = false

    init(model: AppModel) {
        self.model = model
        model.objectWillChange.sink { [weak self] _ in
            guard let self = self, !self.schedulePending else { return }
            self.schedulePending = true
            DispatchQueue.main.async { self.schedulePending = false; self.update() }
        }.store(in: &subscriptions)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.update() }
        NotificationCenter.default.addObserver(forName: .init("IslandCollapse"), object: nil, queue: .main) { [weak self] _ in self?.model.expanded = false }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.model.expanded = false; self?.update() }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.model.expanded = false }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            if event.type == .keyDown && event.keyCode == 53 { self?.model.expanded = false }
            else if event.type != .keyDown && event.window !== self?.appsPanel && event.window !== self?.statusPanel && event.window !== self?.detailPanel { self?.model.expanded = false }
            return event
        }
        update()
    }

    private var screen: NSScreen? { NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first }

    func update() {
        guard let screen = screen, (model.showTasks || model.preview), !model.visibleTasks.isEmpty,
              model.preview || model.showInFullscreen || !frontAppIsFullscreen(on: screen) else {
            hidePanels(); return
        }
        let placement = NotchGeometry.islandFrames(screen: screen.frame, safeTop: screen.safeAreaInsets.top,
                                                  auxiliaryLeft: screen.auxiliaryTopLeftArea, auxiliaryRight: screen.auxiliaryTopRightArea,
                                                  appCount: model.islandTasks.count, compact: model.compact)
        if let placement = placement {
            if appsPanel == nil {
                appsPanel = makePanel(frame: placement.left, title: "隐岛应用", view: IslandWingView(model: model, isLeft: true))
                statusPanel = makePanel(frame: placement.right, title: "隐岛状态", view: IslandWingView(model: model, isLeft: false))
            }
            appsPanel?.setFrame(placement.left, display: true)
            statusPanel?.setFrame(placement.right, display: true)
            appsPanel?.orderFrontRegardless()
            statusPanel?.orderFrontRegardless()
        } else {
            appsPanel?.orderOut(nil)
            statusPanel?.orderOut(nil)
        }
        guard model.expanded else {
            detailPanel?.orderOut(nil)
            wasExpanded = false
            return
        }
        let width: CGFloat = min(360, screen.frame.width)
        let height: CGFloat = min(252, 63 + CGFloat(model.visibleTasks.count) * 63)
        let center = placement?.notch.midX ?? screen.frame.midX
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, 26)
        let frame = NSRect(x: min(max(center - width / 2, screen.frame.minX), screen.frame.maxX - width), y: top - height, width: width, height: height)
        if detailPanel == nil {
            detailPanel = makePanel(frame: frame, title: "隐岛任务详情", view: IslandView(model: model, onSettings: { [weak self] in self?.onSettings() }))
        }
        detailPanel?.setFrame(frame, display: true)
        detailPanel?.orderFrontRegardless()
        if !wasExpanded { detailPanel?.makeKey() }
        wasExpanded = true
    }

    private func makePanel<Content: View>(frame: NSRect, title: String, view: Content) -> TaskPanel {
        let window = TaskPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.title = title
        window.isOpaque = false
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.isFloatingPanel = true
        // isFloatingPanel resets the window level, so apply the menu-bar level last.
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.contentView = NSHostingView(rootView: view)
        return window
    }

    private func hidePanels() {
        appsPanel?.orderOut(nil)
        statusPanel?.orderOut(nil)
        detailPanel?.orderOut(nil)
        wasExpanded = false
    }

    private func frontAppIsFullscreen(on screen: NSScreen) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return windows.contains {
            guard ($0[kCGWindowOwnerPID as String] as? Int32) == front.processIdentifier,
                  ($0[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = $0[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            return NotchGeometry.isFullscreen(window: rect, screen: screen.frame, primaryTop: NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY, safeTop: screen.safeAreaInsets.top)
        }
    }
}
