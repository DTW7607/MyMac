import Foundation
import RemoteClientCore
import RemoteProtocol
import XCTest

final class ShortcutArtworkCacheTests: XCTestCase {
    func testPrefetchCoversOffscreenActionsAndPrioritizesMisses() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var cache = ShortcutArtworkCache(directory: directory)
        cache.select(UUID())
        let actions = (1...17).map { ActionReference(id: UUID(), name: String($0)) }
        let cached = try XCTUnwrap(ShortcutArtwork(id: actions[0].id, rgb: 1, mask: Data(repeating: 0, count: 400)))
        cache.merge([cached])
        let batches = cache.batches(for: actions)
        XCTAssertEqual(batches.map(\.count), [4, 4, 4, 4, 1])
        XCTAssertEqual(batches.flatMap { $0 }, actions.dropFirst().map(\.id) + [cached.id])
        XCTAssertTrue(cache.batches(for: []).isEmpty)
    }

    func testPersistentCacheIsPeerScopedAndPruned() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let peer = UUID()
        let first = try XCTUnwrap(ShortcutArtwork(id: UUID(), rgb: 1, mask: Data(repeating: 31, count: 400)))
        let second = try XCTUnwrap(ShortcutArtwork(id: UUID(), rgb: 2, mask: Data(repeating: 42, count: 400)))
        var cache = ShortcutArtworkCache(directory: directory)
        cache.select(peer)
        cache.merge([first, second])
        var reopened = ShortcutArtworkCache(directory: directory)
        reopened.select(peer)
        XCTAssertEqual(reopened.items, cache.items)
        reopened.retain([second.id])
        XCTAssertEqual(reopened.items, [second.id: second])
        reopened.select(UUID())
        XCTAssertTrue(reopened.items.isEmpty)
        reopened.select(peer)
        XCTAssertEqual(reopened.items, [second.id: second])
        reopened.forget()
        reopened.select(peer)
        XCTAssertTrue(reopened.items.isEmpty)
    }
}
