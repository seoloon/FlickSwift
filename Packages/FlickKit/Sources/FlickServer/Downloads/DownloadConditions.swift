#if !os(tvOS)
import Foundation
import Network
import Synchronization

// When downloads may run (D-C5-6): Wi-Fi only unless `downloads.cellular`,
// and never in Low Power Mode or when the device is too warm (adapted: a
// low battery is Low Power Mode). Losing a condition holds the queue (grants
// freed, items queued with a note), never fails it; it runs again by itself
// when the condition is back.

/// What `NWPathMonitor` says about the network.
public struct PathState: Equatable, Sendable {
    public var satisfied: Bool
    /// Cellular, or a hotspot.
    public var expensive: Bool
    /// Low Data Mode.
    public var constrained: Bool

    public init(satisfied: Bool, expensive: Bool, constrained: Bool) {
        self.satisfied = satisfied
        self.expensive = expensive
        self.constrained = constrained
    }

    init(_ path: NWPath) {
        self.init(satisfied: path.status == .satisfied, expensive: path.isExpensive, constrained: path.isConstrained)
    }
}

public enum DownloadConditions {
    /// Why downloads wait now, or nil when they may run.
    public static func hold(path: PathState, lowPower: Bool, thermal: ProcessInfo.ThermalState, cellular: Bool) -> String? {
        if !path.satisfied { return "Waiting for the network" }
        if (path.expensive || path.constrained) && !cellular { return "Waiting for Wi-Fi" }
        if lowPower { return "Paused: Low Power Mode" }
        if thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue { return "Paused: the device is too warm" }
        return nil
    }
}

/// Watches the network, Low Power Mode and the device's heat, and holds or releases
/// the manager's queue. Its handlers run on a private queue or the poster's thread,
/// never the MainActor; the manager hears the changes in order.
public final class ConditionMonitor: @unchecked Sendable {
    private struct Change: Sendable {
        let hold: String?
        let restored: Bool
    }

    private let cellular: Bool
    private let monitor = NWPathMonitor()
    private let path = Mutex<PathState?>(nil)
    private let changes: AsyncStream<Change>.Continuation
    private let consumer: Task<Void, Never>
    /// Set in `init` only.
    private var observers: [any NSObjectProtocol] = []

    /// `cellular`: `downloads.cellular`, the value the transport's session was made with.
    public init(manager: DownloadManager, cellular: Bool) {
        self.cellular = cellular
        let (stream, continuation) = AsyncStream.makeStream(of: Change.self)
        changes = continuation
        consumer = Task {
            for await change in stream {
                await manager.hold(change.hold)
                if change.restored { await manager.connectivityRestored() }
            }
        }
        monitor.pathUpdateHandler = { [weak self] newPath in self?.update(PathState(newPath)) }
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.update(nil)
            })
        }
        monitor.start(queue: DispatchQueue(label: "com.seoloon.flick.downloads.conditions"))
    }

    deinit {
        monitor.cancel()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        changes.finish()
        consumer.cancel()
    }

    /// A new path, or nil when only the power or heat changed.
    private func update(_ newPath: PathState?) {
        let info = ProcessInfo.processInfo
        let (lowPower, thermal) = (info.isLowPowerModeEnabled, info.thermalState)
        path.withLock { current in
            let old = current
            // Nothing is known before the monitor's first answer.
            guard let now = newPath ?? old else { return }
            current = now
            let hold = DownloadConditions.hold(path: now, lowPower: lowPower, thermal: thermal, cellular: cellular)
            // Yielded under the lock, so two changes never swap.
            changes.yield(Change(hold: hold, restored: old.map { !$0.satisfied && now.satisfied } ?? false))
        }
    }
}
#endif
