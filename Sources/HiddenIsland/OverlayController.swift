import AppKit
import SwiftUI
import Combine
import IslandCore

final class IslandScene: ObservableObject {
    @Published var frame = CGRect.zero
    @Published var placement: IslandPlacement?
    @Published var expansion: CGFloat = 0
    @Published var quickControls = false
}

private final class TaskPanel: NSPanel {
    var permitsKey = false
    override var canBecomeKey: Bool { permitsKey }
    override var canBecomeMain: Bool { false }
    // Borderless panels must be allowed into the menu-bar safe area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let editor = firstResponder as? NSTextView {
            switch event.charactersIgnoringModifiers {
            case "a": editor.selectAll(nil)
            case "c": editor.copy(nil)
            case "v": editor.paste(nil)
            case "x": editor.cut(nil)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class IslandAnimation: NSAnimation {
    var step: ((CGFloat) -> Void)?
    override var currentProgress: NSAnimation.Progress {
        didSet { step?(CGFloat(currentValue)) }
    }
}

struct FileDragGesture {
    private var initialPasteboardChangeCount: Int?

    mutating func mouseDown(isLocal: Bool, pasteboardChangeCount: Int) {
        initialPasteboardChangeCount = isLocal ? nil : pasteboardChangeCount
    }

    mutating func mouseUp() { initialPasteboardChangeCount = nil }

    func hasNewExternalDrag(pasteboardChangeCount: Int) -> Bool {
        guard let initialPasteboardChangeCount else { return false }
        return pasteboardChangeCount != initialPasteboardChangeCount
    }
}

final class OverlayController {
    let model: AppModel
    var onSettings: () -> Void = {}
    private let scene = IslandScene()
    private var panel: TaskPanel?
    private var animation: IslandAnimation?
    private var targetFrame: CGRect?
    private var targetExpanded = false
    private var hoverWork: DispatchWorkItem?
    private var subscriptions: Set<AnyCancellable> = []
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var dragMonitor: Any?
    private var localDragMonitor: Any?
    private var fileDragGesture = FileDragGesture()
    private var dragRestore: (section: IslandDetailSection, expanded: Bool)?
    private var dragCompletion: DispatchWorkItem?
    private var dragWatch: Timer?
    private var auxiliaryInteraction: Bool { AuxiliaryInteractionTracker.shared.isActive }
    private var schedulePending = false

    init(model: AppModel) {
        self.model = model
        model.objectWillChange.sink { [weak self] _ in
            guard let self = self, !self.schedulePending else { return }
            self.schedulePending = true
            DispatchQueue.main.async { self.schedulePending = false; self.update() }
        }.store(in: &subscriptions)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.update() }
        NotificationCenter.default.addObserver(forName: .init("IslandCollapse"), object: nil, queue: .main) { [weak self] _ in self?.cancelInteraction() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.model.expanded = false; self?.update() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.update() }
        NotificationCenter.default.addObserver(forName: .init("IslandFileDragEntered"), object: nil, queue: .main) { [weak self] _ in self?.beginFileDrag() }
        NotificationCenter.default.addObserver(forName: .init("IslandFileDropAccepted"), object: nil, queue: .main) { [weak self] _ in self?.endFileDrag(accepted: true) }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            if event.type == .leftMouseDown {
                self?.fileDragGesture.mouseDown(isLocal: false, pasteboardChangeCount: NSPasteboard(name: .drag).changeCount)
            }
            guard let self = self, !self.auxiliaryInteraction, self.dragRestore == nil else { return }
            self.model.expanded = false
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            if event.type == .leftMouseDown {
                self?.fileDragGesture.mouseDown(isLocal: true, pasteboardChangeCount: NSPasteboard(name: .drag).changeCount)
            }
            if event.type == .keyDown && event.keyCode == 53,
               let self, !self.auxiliaryInteraction, event.window === self.panel {
                self.cancelInteraction()
            }
            else if event.type != .keyDown && event.window !== self?.panel && self?.auxiliaryInteraction != true && self?.dragRestore == nil { self?.model.expanded = false }
            return event
        }
        dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in self?.trackFileDrag(event) }
        localDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.trackFileDrag(event)
            return event
        }
        update()
    }

    private var screen: NSScreen? { NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first }

    func update() {
        if !model.showShelf && dragRestore != nil { endFileDrag(accepted: false); return }
        guard let screen = screen, model.hasActivity,
              model.preview || model.showInFullscreen || !frontAppIsFullscreen(on: screen) else {
            hide(); return
        }
        if scene.quickControls && (model.expanded || model.displayedMusic == nil || !model.hoverMusicControls) { scene.quickControls = false }
        let apps = model.compactSections.contains(.tasks) ? max(1, model.islandTasks.count) : 0
        guard let placement = NotchGeometry.islandFrames(screen: screen.frame, safeTop: screen.safeAreaInsets.top,
            auxiliaryLeft: screen.auxiliaryTopLeftArea, auxiliaryRight: screen.auxiliaryTopRightArea,
            appCount: apps, compact: model.compact, music: model.compactSections.contains(.music), transport: scene.quickControls,
            utilityCount: model.utilityCount) else { hide(); return }
        let frame = model.expanded ? NotchGeometry.expandedFrame(placement: placement, screen: screen.frame, contentHeight: model.detailHeight) ?? placement.frame : placement.frame
        if scene.placement != placement { scene.placement = placement }
        if panel == nil {
            scene.frame = placement.frame
            let window = TaskPanel(contentRect: placement.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.backgroundColor = .clear
            window.title = "隐岛"
            window.isOpaque = false
            window.hasShadow = false
            window.hidesOnDeactivate = false
            window.isFloatingPanel = true
            window.becomesKeyOnlyIfNeeded = true
            window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            let host = NSHostingView(rootView: IslandView(model: model, scene: scene,
                onSettings: { [weak self] in self?.onSettings() }, onHover: { [weak self] in self?.hover($0) }))
            host.sizingOptions = []
            window.contentView = host
            panel = window
        }
        panel?.permitsKey = model.expanded
        if !model.expanded { panel?.resignKey() }
        guard targetFrame != frame || targetExpanded != model.expanded || panel?.isVisible != true else { return }
        let opening = model.expanded && !targetExpanded
        targetExpanded = model.expanded
        targetFrame = frame
        panel?.orderFrontRegardless()
        transition(to: frame, expansion: model.expanded ? 1 : 0)
        if opening { panel?.makeKey() }
    }

    private func hover(_ inside: Bool) {
        hoverWork?.cancel()
        guard model.hoverMusicControls, model.displayedMusic != nil, !model.expanded else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.model.expanded else { return }
            self.scene.quickControls = inside
            self.update()
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (inside ? 0.2 : 0.35), execute: work)
    }

    private func trackFileDrag(_ event: NSEvent) {
        if event.type == .leftMouseUp {
            fileDragGesture.mouseUp()
            scheduleDragEnd()
            return
        }
        guard model.showShelf, !auxiliaryInteraction, let screen = screen else { return }
        let pointer = NSEvent.mouseLocation
        if dragRestore != nil {
            if let frame = panel?.frame, !frame.insetBy(dx: -40, dy: -40).contains(pointer) { endFileDrag(accepted: false) }
            return
        }
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return }
        let trigger = CGRect(x: left.maxX - 80, y: screen.frame.maxY - screen.safeAreaInsets.top - 36,
                             width: right.minX - left.maxX + 160, height: screen.safeAreaInsets.top + 36)
        let pasteboard = NSPasteboard(name: .drag)
        // The drag pasteboard survives mouse-up; old file URLs are not a new drag.
        guard trigger.contains(pointer), fileDragGesture.hasNewExternalDrag(pasteboardChangeCount: pasteboard.changeCount),
              pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else { return }
        beginFileDrag()
    }

    private func beginFileDrag() {
        guard model.showShelf, !auxiliaryInteraction, dragRestore == nil else { return }
        dragRestore = (model.detailSection, model.expanded)
        dragCompletion?.cancel()
        hoverWork?.cancel()
        scene.quickControls = false
        model.shelfDragActive = true
        model.presentDetail(.files)
        update()
        dragWatch = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if NSEvent.pressedMouseButtons & 1 == 0 { self.scheduleDragEnd() }
        }
    }

    private func cancelInteraction() {
        if dragRestore != nil { endFileDrag(accepted: false) }
        else { model.expanded = false }
    }

    private func scheduleDragEnd() {
        guard dragRestore != nil, dragCompletion == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.endFileDrag(accepted: false) }
        dragCompletion = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func endFileDrag(accepted: Bool) {
        dragCompletion?.cancel()
        dragCompletion = nil
        dragWatch?.invalidate()
        dragWatch = nil
        let previous = dragRestore
        dragRestore = nil
        model.shelfDragActive = false
        // A later tab click or collapse takes precedence over delayed drag cleanup.
        if !accepted, model.detailSection == .files, model.expanded, let previous = previous {
            model.detailSection = model.availableSections.contains(previous.section) ? previous.section : .tasks
            model.expanded = previous.expanded
        }
        update()
    }

    private func transition(to target: CGRect, expansion: CGFloat, hideAfter: Bool = false) {
        animation?.stop()
        let from = panel?.frame ?? target
        let fromExpansion = scene.expansion
        let apply: (CGFloat) -> Void = { [weak self] progress in
            guard let self = self else { return }
            let mix: (CGFloat, CGFloat) -> CGFloat = { $0 + ($1 - $0) * progress }
            let rect = CGRect(x: mix(from.minX, target.minX), y: mix(from.minY, target.minY),
                              width: mix(from.width, target.width), height: mix(from.height, target.height))
            self.scene.frame = rect
            self.scene.expansion = mix(fromExpansion, expansion)
            self.panel?.setFrame(rect, display: true)
            if progress >= 1 && hideAfter { self.panel?.orderOut(nil) }
        }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, from != target else { apply(1); return }
        let animator = IslandAnimation(duration: 0.26, animationCurve: .easeInOut)
        animator.animationBlockingMode = .nonblocking
        animator.frameRate = Float(min(screen?.maximumFramesPerSecond ?? 60, 120))
        animator.step = apply
        animation = animator
        animator.start()
    }

    private func hide() {
        panel?.permitsKey = false
        panel?.resignKey()
        hoverWork?.cancel()
        if scene.quickControls { scene.quickControls = false }
        guard targetFrame != nil else { return }
        targetFrame = nil
        targetExpanded = false
        if let notch = scene.placement?.notch { transition(to: notch, expansion: 0, hideAfter: true) }
        else { animation?.stop(); panel?.orderOut(nil) }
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
