import AppKit
import SwiftUI

enum ShelfDragPolicy {
    static func operationMask(for context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy] : []
    }
}

final class ShelfDragLifecycle {
    let url: URL

    private let offeredOperations: NSDragOperation
    private let onAccepted: () -> Void
    private let stopAccessing: () -> Void
    private let endInteraction: () -> Void
    private let isAccessing: Bool
    private var isFinished = false

    init(
        url: URL,
        offeredOperations: NSDragOperation = [.copy],
        onAccepted: @escaping () -> Void,
        startAccessing: () -> Bool,
        stopAccessing: @escaping () -> Void,
        beginInteraction: () -> Void = {},
        endInteraction: @escaping () -> Void = {}
    ) {
        self.url = url
        self.offeredOperations = offeredOperations
        self.onAccepted = onAccepted
        self.stopAccessing = stopAccessing
        self.endInteraction = endInteraction
        isAccessing = startAccessing()
        beginInteraction()
    }

    convenience init(url: URL, onAccepted: @escaping () -> Void, interactionID: UUID) {
        self.init(
            url: url,
            onAccepted: onAccepted,
            startAccessing: { url.startAccessingSecurityScopedResource() },
            stopAccessing: { url.stopAccessingSecurityScopedResource() },
            endInteraction: { AuxiliaryInteractionTracker.shared.end(interactionID) }
        )
    }

    func finish(operation: NSDragOperation) {
        guard !isFinished else { return }
        isFinished = true
        if isAccessing { stopAccessing() }
        endInteraction()

        let acceptedOperations: NSDragOperation = [.copy, .link]
        let accepted = operation.intersection(acceptedOperations)
        if !accepted.intersection(offeredOperations).isEmpty {
            onAccepted()
        }
    }

    deinit {
        guard !isFinished else { return }
        if isAccessing { stopAccessing() }
        endInteraction()
    }
}

struct ShelfDragSource<Content: View>: NSViewRepresentable {
    let url: URL
    let onAccepted: () -> Void
    private let content: Content

    init(url: URL, onAccepted: @escaping () -> Void,
         @ViewBuilder content: () -> Content) {
        self.url = url
        self.onAccepted = onAccepted
        self.content = content()
    }

    func makeNSView(context: Context) -> ShelfDragContainerView<Content> {
        let view = ShelfDragContainerView(rootView: content)
        view.configure(url: url, onAccepted: onAccepted)
        return view
    }

    func updateNSView(_ nsView: ShelfDragContainerView<Content>, context: Context) {
        nsView.hostingView.rootView = content
        nsView.configure(url: url, onAccepted: onAccepted)
    }
}

final class ShelfDragContentHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class ShelfDragContainerView<Content: View>: NSView, NSDraggingSource {
    private static var dragThreshold: CGFloat { 4 }

    let hostingView: ShelfDragContentHostingView<Content>
    private var currentURL: URL?
    private var currentOnAccepted: (() -> Void)?
    private var mouseDownPoint: NSPoint?
    private var pendingInteraction: UUID?
    private var sessions: [ObjectIdentifier: ShelfDragLifecycle] = [:]

    init(rootView: Content) {
        hostingView = ShelfDragContentHostingView(rootView: rootView)
        super.init(frame: .zero)
        addSubview(hostingView)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: hostingView.intrinsicContentSize.height)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func configure(url: URL, onAccepted: @escaping () -> Void) {
        currentURL = url
        currentOnAccepted = onAccepted
    }

    override func mouseDown(with event: NSEvent) {
        endPendingInteraction()
        pendingInteraction = AuxiliaryInteractionTracker.shared.begin()
        mouseDownPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint,
              let url = currentURL,
              let onAccepted = currentOnAccepted,
              let interactionID = pendingInteraction else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - start.x, point.y - start.y) >= Self.dragThreshold else { return }
        mouseDownPoint = nil
        pendingInteraction = nil

        let lifecycle = ShelfDragLifecycle(url: url, onAccepted: onAccepted,
                                           interactionID: interactionID)
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(bounds, contents: dragImage())
        let session = beginDraggingSession(with: [item], event: event, source: self)
        sessions[ObjectIdentifier(session)] = lifecycle
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        endPendingInteraction()
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        ShelfDragPolicy.operationMask(for: context)
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        sessions.removeValue(forKey: ObjectIdentifier(session))?.finish(operation: operation)
    }

    private func dragImage() -> NSImage {
        let size = bounds.size
        guard size.width > 0, size.height > 0,
              let representation = bitmapImageRepForCachingDisplay(in: bounds) else {
            return NSImage(size: NSSize(width: 1, height: 1))
        }
        cacheDisplay(in: bounds, to: representation)
        let image = NSImage(size: size)
        image.addRepresentation(representation)
        return image
    }

    private func endPendingInteraction() {
        guard let pendingInteraction else { return }
        self.pendingInteraction = nil
        AuxiliaryInteractionTracker.shared.end(pendingInteraction)
    }

    deinit { endPendingInteraction() }
}
