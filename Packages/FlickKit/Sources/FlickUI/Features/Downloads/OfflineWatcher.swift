#if !os(tvOS)
import Foundation
import Network
import Observation
import OSLog
import FlickCore
import FlickCatalog

/// Offline mode: when no server answers, Flick shows the downloaded titles only.
/// Asks every connected server at launch, when the network changes, and every
/// 60 s (15 s while offline); on a flip the catalogue follows
/// (`Catalog.setOffline`) and the screens read again (`changed`). Port of
/// `offline_check` (`DESK/app/src/commands/offline.rs`) and of
/// `ui/src/features/downloads/OfflineWatcher.tsx`. Not on tvOS (D-C5-2).
@MainActor @Observable
public final class OfflineWatcher {
    nonisolated static let probeTimeout: Duration = .seconds(4)
    nonisolated static let onlineEvery: Duration = .seconds(60)
    nonisolated static let offlineEvery: Duration = .seconds(15)

    public private(set) var offline = false

    @ObservationIgnored private let catalog: Catalog
    @ObservationIgnored private let changed: @MainActor (Bool) async -> Void
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var paths: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var checking = false
    nonisolated private static let log = Logger(subsystem: "com.seoloon.flick", category: "offline")

    /// `changed`: the mode flipped, the libraries and Home must be read again.
    public init(catalog: Catalog, changed: @escaping @MainActor (Bool) async -> Void) {
        self.catalog = catalog
        self.changed = changed
    }

    /// Checks at once (the monitor's first answer), then on each network change and on the timer. Once.
    public func start() {
        guard monitor == nil else { return }
        let (monitor, changes) = Self.pathChanges()
        self.monitor = monitor
        paths = Task { [weak self] in
            // The monitor answers at once with the current path: that is the launch check.
            for await _ in changes { await self?.check() }
        }
        schedule()
    }

    /// Whether every connected server is out of reach (and there is at least one). A server
    /// that answers "unauthorized" is reachable: that is not being offline.
    @discardableResult
    public func check() async -> Bool {
        // shortcut: a check asked while one runs is dropped; the next change or tick asks again.
        guard !checking else { return offline }
        checking = true
        defer { checking = false }
        let servers = await catalog.servers
        let timeout = Self.probeTimeout
        let statuses = await withTaskGroup(of: ServerStatus?.self) { group in
            for server in servers { group.addTask { await Self.probe(server, timeout) } }
            var all: [ServerStatus?] = []
            for await status in group { all.append(status) }
            return all
        }
        let now = Self.isOffline(statuses)
        if await catalog.isOffline != now {
            await catalog.setOffline(now)
            Self.log.info("mode changed, offline: \(now, privacy: .public)")
        }
        if offline != now {
            offline = now
            // What was fetched from the servers (or from the downloads) is no longer what to show.
            // Its own task: a check run by the timer is cancelled by `schedule`, and a cancelled
            // reload would fail every server.
            let notify = self.changed
            await Task { await notify(now) }.value
            schedule()
        }
        return now
    }

    /// `nil`: no answer within `timeout`.
    nonisolated static func isOffline(_ statuses: [ServerStatus?]) -> Bool {
        !statuses.isEmpty && statuses.allSatisfy { status in
            switch status {
            case .online?, .unauthorized?: false
            default: true
            }
        }
    }

    private nonisolated static func probe(_ server: any MediaProvider, _ timeout: Duration) async -> ServerStatus? {
        await withTaskGroup(of: ServerStatus?.self) { group in
            group.addTask { await server.status() }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// The timer, at the pace of the mode.
    private func schedule() {
        guard monitor != nil else { return }
        timer?.cancel()
        let every = offline ? Self.offlineEvery : Self.onlineEvery
        timer = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: every) } catch { return }
                await self?.check()
            }
        }
    }

    /// Network changes, off the main actor (the monitor's handler belongs to Network).
    private nonisolated static func pathChanges() -> (NWPathMonitor, AsyncStream<Void>) {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { _ in continuation.yield() }
        monitor.start(queue: DispatchQueue(label: "com.seoloon.flick.offline"))
        return (monitor, stream)
    }
}
#endif
