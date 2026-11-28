#if !os(tvOS)
import Testing
import Foundation
import FlickCore
import FlickStorage
import FlickCatalog
import FlickTestSupport
@testable import FlickUI

// `offline_check` (DESK `app/src/commands/offline.rs`) and `checkOffline` of
// `ui/src/features/downloads/OfflineWatcher.tsx`: the servers' answers decide
// the mode, the catalogue follows, the screens are told once per flip.

/// The flips the screens were told about.
@MainActor private final class Flips {
    var all: [Bool] = []
    /// Whether each `changed` ran in a cancelled task.
    var cancelled: [Bool] = []
}

@MainActor @Suite struct OfflineWatcherTests {
    private func watcher(_ statuses: [ServerStatus]) async throws -> (OfflineWatcher, Catalog, Flips) {
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 60)
        for status in statuses {
            let provider = FakeProvider()
            provider.statusResult = status
            await catalog.add(provider)
        }
        let flips = Flips()
        let watcher = OfflineWatcher(catalog: catalog) {
            flips.all.append($0)
            flips.cancelled.append(Task.isCancelled)
        }
        return (watcher, catalog, flips)
    }

    private static let down = ServerStatus.unreachable(error: "connection refused")
    private static let up = ServerStatus.online(latencyMs: 3, url: URL(string: "http://jf.local/")!)

    @Test func everyServerOutOfReachIsOffline() async throws {
        let (watcher, catalog, flips) = try await self.watcher([Self.down, Self.down])
        #expect(await watcher.check())
        #expect(watcher.offline)
        #expect(await catalog.isOffline)
        #expect(await watcher.check(), "still offline")
        #expect(flips.all == [true], "the screens are told once")

        let (online, onlineCatalog, _) = try await self.watcher([Self.down, Self.up])
        #expect(!(await online.check()), "one server answering is enough")
        #expect(!(await onlineCatalog.isOffline))
        #expect(OfflineWatcher.isOffline([nil, Self.down]), "no answer in time is out of reach")
    }

    /// A flip found by a timer tick: `schedule` cancels the tick's task, never the reload it asks for.
    @Test func aFlipFoundInACancelledTaskStillReloads() async throws {
        let (watcher, _, flips) = try await self.watcher([Self.down])
        let tick = Task { @MainActor in await watcher.check() }
        tick.cancel()
        #expect(await tick.value)
        #expect(flips.all == [true])
        #expect(flips.cancelled == [false], "the libraries and Home reload in a live task")
    }

    @Test func anUnauthorizedServerIsReachable() async throws {
        let (watcher, catalog, flips) = try await self.watcher([Self.down, .unauthorized])
        #expect(!(await watcher.check()))
        #expect(!watcher.offline)
        #expect(!(await catalog.isOffline))
        #expect(flips.all.isEmpty)
    }

    @Test func noServerIsNotOffline() async throws {
        let (watcher, catalog, _) = try await self.watcher([])
        #expect(!(await watcher.check()))
        #expect(!(await catalog.isOffline))
        #expect(!OfflineWatcher.isOffline([]))
    }
}
#endif
