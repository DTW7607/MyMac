import Foundation
import RemoteProtocol

/// A single, replaceable cache scoped to the authenticated peer, never its
/// display name. No shortcut names, commands or inputs go to disk.
public struct ShortcutArtworkCache {
    private struct Record: Codable {
        var mac: UUID
        var items: [UUID: ShortcutArtwork]
    }

    public private(set) var mac: UUID?
    public private(set) var items: [UUID: ShortcutArtwork] = [:]
    private let file: URL

    public init(directory: URL = URL.cachesDirectory) {
        file = directory.appendingPathComponent("MyMac-shortcut-artwork-v2.json")
    }

    public mutating func select(_ id: UUID) {
        guard mac != id else { return }
        mac = id
        items = [:]
        if let data = try? Data(contentsOf: file),
           let cache = try? JSONDecoder().decode(Record.self, from: data), cache.mac == id {
            items = cache.items.filter { $0.key == $0.value.id }
        }
    }

    /// Fill misses first. Known fingerprints let the Mac omit unchanged masks.
    public func batches(for actions: [ActionReference]) -> [[UUID]] {
        let ids = actions.map(\.id)
        let ordered = ids.filter { items[$0] == nil } + ids.filter { items[$0] != nil }
        return stride(from: 0, to: ordered.count, by: 4).map {
            Array(ordered[$0..<min($0 + 4, ordered.count)])
        }
    }

    public mutating func merge(_ updates: [ShortcutArtwork]) {
        guard mac != nil, updates.contains(where: { items[$0.id] != $0 }) else { return }
        for item in updates { items[item.id] = item }
        persist()
    }

    public mutating func retain(_ ids: Set<UUID>) {
        guard !items.keys.allSatisfy(ids.contains) else { return }
        items = items.filter { ids.contains($0.key) }
        persist()
    }

    public mutating func forget() {
        mac = nil
        items.removeAll()
        try? FileManager.default.removeItem(at: file)
    }

    private func persist() {
        guard let mac, let data = try? JSONEncoder().encode(Record(mac: mac, items: items)) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtection])
    }
}
