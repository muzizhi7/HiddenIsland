import Combine
import Foundation

struct ShelfItem: Identifiable, Codable, Equatable {
    let id: UUID
    let name: String
    let url: URL
    let addedAt: Date

    init(id: UUID = UUID(), name: String, url: URL, addedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.url = url
        self.addedAt = addedAt
    }
}

struct ShelfDropBatch {
    let urls: [URL]
    let failedDecodes: Int

    var hasAcceptedLocalURL: Bool {
        urls.contains { $0.isFileURL && FileManager.default.fileExists(atPath: $0.standardizedFileURL.path) }
    }

    var decodingError: String? {
        failedDecodes > 0 ? "有 \(failedDecodes) 个拖入项目无法读取" : nil
    }
}

final class ShelfStore: ObservableObject {
    private enum StorageError: Error { case duplicateIdentifier }
    @Published private(set) var items: [ShelfItem] = []
    @Published private(set) var error: String?

    private struct StoredReference: Codable {
        let item: ShelfItem
        let bookmark: Data
    }

    private let directory: URL
    private let storageURL: URL
    private var references: [UUID: StoredReference] = [:]

    init(directory: URL) {
        self.directory = directory
        storageURL = directory.appendingPathComponent("shelf.json")
        load()
    }

    func add(urls: [URL]) {
        var messages: [String] = []
        var nextItems = items
        var nextReferences = references
        var knownPaths = Set(nextItems.map { normalizedPath($0.url) })

        for candidate in urls {
            guard candidate.isFileURL else {
                messages.append("\(candidate.absoluteString)：仅支持本地文件或文件夹")
                continue
            }
            let url = candidate.standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else {
                messages.append("\(url.lastPathComponent)：文件不存在")
                continue
            }
            let path = normalizedPath(url)
            guard !knownPaths.contains(path) else { continue }
            guard nextItems.count < 20 else {
                messages.append("暂存架最多保存 20 项")
                continue
            }

            do {
                let bookmark = try url.bookmarkData(options: .withSecurityScope,
                                                    includingResourceValuesForKeys: nil,
                                                    relativeTo: nil)
                let item = ShelfItem(name: FileManager.default.displayName(atPath: url.path), url: url)
                nextItems.append(item)
                nextReferences[item.id] = StoredReference(item: item, bookmark: bookmark)
                knownPaths.insert(path)
            } catch {
                messages.append("\(url.lastPathComponent)：无法保存文件引用")
            }
        }

        if nextItems != items {
            if let persistenceError = persist(items: nextItems, references: nextReferences) {
                messages.append(persistenceError)
            } else {
                items = nextItems
                references = nextReferences
            }
        }
        error = messages.isEmpty ? nil : messages.joined(separator: "\n")
    }

    func remove(_ item: ShelfItem) {
        guard items.contains(where: { $0.id == item.id }) else { return }
        let nextItems = items.filter { $0.id != item.id }
        var nextReferences = references
        nextReferences[item.id] = nil
        if let persistenceError = persist(items: nextItems, references: nextReferences) {
            error = persistenceError
        } else {
            items = nextItems
            references = nextReferences
            error = nil
        }
    }

    func clear() {
        guard !items.isEmpty else { error = nil; return }
        if let persistenceError = persist(items: [], references: [:]) {
            error = persistenceError
        } else {
            items.removeAll()
            references.removeAll()
            error = nil
        }
    }

    func resolvedURL(for item: ShelfItem) -> URL? {
        guard let reference = references[item.id] else { return nil }
        var stale = false
        if let resolved = try? URL(resolvingBookmarkData: reference.bookmark,
                                   options: [.withSecurityScope, .withoutUI],
                                   relativeTo: nil,
                                   bookmarkDataIsStale: &stale),
           FileManager.default.fileExists(atPath: resolved.path) {
            return resolved.standardizedFileURL
        }
        let fallback = item.url.standardizedFileURL
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }

    func reportError(_ message: String?) {
        guard let message, !message.isEmpty else { return }
        error = [error, message].compactMap { $0 }.joined(separator: "\n")
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            let data = try Data(contentsOf: storageURL)
            let loaded = try JSONDecoder().decode([StoredReference].self, from: data)
            let bounded = Array(loaded.prefix(20))
            guard Set(bounded.map(\.item.id)).count == bounded.count else {
                throw StorageError.duplicateIdentifier
            }
            items = bounded.map(\.item)
            references = Dictionary(uniqueKeysWithValues: bounded.map { ($0.item.id, $0) })
        } catch {
            quarantineCorruptStorage()
        }
    }

    private func quarantineCorruptStorage() {
        let formatter = ISO8601DateFormatter()
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let quarantineURL = directory.appendingPathComponent("shelf.corrupt-\(stamp)-\(UUID().uuidString).json")
        do {
            try FileManager.default.moveItem(at: storageURL, to: quarantineURL)
            error = "暂存架数据已损坏，原文件已保留为 \(quarantineURL.lastPathComponent)"
        } catch {
            self.error = "暂存架数据已损坏，且无法隔离原文件：\(error.localizedDescription)"
        }
    }

    private func persist(items: [ShelfItem], references: [UUID: StoredReference]) -> String? {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let ordered = items.compactMap { references[$0.id] }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(ordered).write(to: storageURL, options: .atomic)
            return nil
        } catch {
            return "无法保存暂存架：\(error.localizedDescription)"
        }
    }

    private func normalizedPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
