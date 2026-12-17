import AppKit

final class AuxiliaryInteractionTracker {
    static let shared = AuxiliaryInteractionTracker()

    private struct Interaction {
        weak var window: NSWindow?
        var tracksWindow = false
        let onEnd: () -> Void
    }

    private var interactions: [UUID: Interaction] = [:]
    private var visibilityWatch: Timer?

    var isActive: Bool {
        refresh()
        return !interactions.isEmpty
    }

    func begin(onEnd: @escaping () -> Void = {}) -> UUID {
        let id = UUID()
        interactions[id] = Interaction(onEnd: onEnd)
        return id
    }

    func attach(_ id: UUID, to window: NSWindow) {
        guard interactions[id] != nil else { return }
        interactions[id]?.window = window
        interactions[id]?.tracksWindow = true
        if visibilityWatch == nil {
            let watch = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.refresh() }
            visibilityWatch = watch
            RunLoop.main.add(watch, forMode: .common)
        }
    }

    func end(_ id: UUID) {
        let interaction = interactions.removeValue(forKey: id)
        if !interactions.values.contains(where: \.tracksWindow) {
            visibilityWatch?.invalidate()
            visibilityWatch = nil
        }
        interaction?.onEnd()
    }

    private func refresh() {
        // Quick Look can order out without closing or resigning key again.
        let hidden = interactions.compactMap { id, interaction in
            interaction.tracksWindow && interaction.window?.isVisible != true ? id : nil
        }
        for id in hidden { end(id) }
    }

    deinit { visibilityWatch?.invalidate() }
}
