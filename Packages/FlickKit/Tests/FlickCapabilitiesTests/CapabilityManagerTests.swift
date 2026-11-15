import Foundation
import Testing
import FlickCore
@testable import FlickCapabilities

// `CapabilityManager` caching (port of `lib.rs`, which has no test of its
// own): the probe runs on first use, then the cache is served until refresh.

private actor ProbeCounter {
    private(set) var count = 0

    func next() -> Int {
        count += 1
        return count
    }
}

private func stubProbe(_ counter: ProbeCounter) -> @Sendable () async -> CapabilityReport {
    {
        let n = await counter.next()
        return CapabilityReport(
            system: SystemCapabilities(os: .macOS, osVersion: "test", arch: "aarch64", cpuThreads: 1),
            displays: [],
            audio: AudioCapabilities(),
            video: VideoCapabilities(),
            probedAt: Date(timeIntervalSince1970: Double(n)),
            notes: ["probe #\(n)"]
        )
    }
}

@Test func managerProbesOnceThenServesTheCache() async {
    let counter = ProbeCounter()
    let manager = CapabilityManager(probe: stubProbe(counter))
    let first = await manager.report()
    let second = await manager.report()
    #expect(first.notes == ["probe #1"])
    #expect(second == first)
    #expect(await counter.count == 1)
}

@Test func refreshReplacesTheCache() async {
    let counter = ProbeCounter()
    let manager = CapabilityManager(probe: stubProbe(counter))
    #expect(await manager.report().notes == ["probe #1"])
    let refreshed = await manager.refresh()
    #expect(refreshed.notes == ["probe #2"])
    #expect(await manager.report() == refreshed)
    #expect(await counter.count == 2)
}

/// Notes produced outside the probes (the mpv engine's `decoder-list` check,
/// Task 10) join the cached report and every later one, once each.
@Test func engineNotesJoinTheReportAndSurviveRefresh() async {
    let counter = ProbeCounter()
    let manager = CapabilityManager(probe: stubProbe(counter))
    await manager.add(notes: ["mpv lacks VC-1"])
    #expect(await manager.report().notes == ["probe #1", "mpv lacks VC-1"])
    await manager.add(notes: ["mpv lacks VC-1"])
    #expect(await manager.report().notes == ["probe #1", "mpv lacks VC-1"])
    #expect(await manager.refresh().notes == ["probe #2", "mpv lacks VC-1"])
}
