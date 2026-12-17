import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct IslandFileDrop: DropDelegate {
    let model: AppModel
    private var acceptsFiles: Bool { model.showShelf && !AuxiliaryInteractionTracker.shared.isActive }

    func validateDrop(info: DropInfo) -> Bool { acceptsFiles && info.hasItemsConforming(to: [UTType.fileURL]) }
    func dropEntered(info: DropInfo) {
        guard acceptsFiles else { return }
        NotificationCenter.default.post(name: .init("IslandFileDragEntered"), object: nil)
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: acceptsFiles ? .copy : .cancel) }
    func performDrop(info: DropInfo) -> Bool {
        guard acceptsFiles else { return false }
        let providers = info.itemProviders(for: [UTType.fileURL])
        guard !providers.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        var failedDecodes = 0
        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                else if let value = item as? URL { url = value }
                else if let value = item as? String { url = URL(string: value) }
                else { url = nil }
                lock.lock()
                if let url = url { urls.append(url) } else { failedDecodes += 1 }
                lock.unlock()
                group.leave()
            }
        }
        group.notify(queue: .main) {
            guard model.showShelf else { return }
            let batch = ShelfDropBatch(urls: urls, failedDecodes: failedDecodes)
            model.shelf.add(urls: batch.urls)
            model.shelf.reportError(batch.decodingError)
            if batch.hasAcceptedLocalURL {
                NotificationCenter.default.post(name: .init("IslandFileDropAccepted"), object: nil)
            }
        }
        return true
    }
}
