#if !os(tvOS)
import Foundation
import Testing
@testable import FlickServer

// D-C5-6: Wi-Fi only by default, nothing in Low Power Mode or when the device
// is too warm; a held queue frees its grants and waits, it never fails.
@Suite struct DownloadConditionsTests {
    typealias T = DownloadManagerTests

    @Test func conditionsHoldForCellularLowPowerAndHeat() {
        let wifi = PathState(satisfied: true, expensive: false, constrained: false)
        let cell = PathState(satisfied: true, expensive: true, constrained: false)
        let lowData = PathState(satisfied: true, expensive: false, constrained: true)
        let none = PathState(satisfied: false, expensive: false, constrained: false)
        let table: [(PathState, Bool, ProcessInfo.ThermalState, Bool, String?)] = [
            (wifi, false, .nominal, false, nil),
            (wifi, false, .fair, false, nil),
            (cell, false, .nominal, false, "Waiting for Wi-Fi"),
            (lowData, false, .nominal, false, "Waiting for Wi-Fi"),
            (cell, false, .nominal, true, nil),
            (lowData, false, .nominal, true, nil),
            (none, false, .nominal, true, "Waiting for the network"),
            (none, true, .critical, false, "Waiting for the network"),
            (wifi, true, .nominal, false, "Paused: Low Power Mode"),
            (cell, true, .nominal, true, "Paused: Low Power Mode"),
            (wifi, false, .serious, false, "Paused: the device is too warm"),
            (wifi, false, .critical, false, "Paused: the device is too warm"),
        ]
        for (path, lowPower, thermal, cellular, want) in table {
            #expect(DownloadConditions.hold(path: path, lowPower: lowPower, thermal: thermal, cellular: cellular) == want,
                    "\(path) lowPower \(lowPower) thermal \(thermal.rawValue) cellular \(cellular)")
        }
    }

    @Test func aHeldQueueReleasesItsGrantsAndNeverFails() async throws {
        let h = try T.harness(hook: { $0 == 1 ? .hang : nil })
        let it = await h.manager.enqueue(T.request)
        try await T.soon { h.fake.snapshot.calls == 2 }
        await h.manager.hold("Waiting for Wi-Fi")
        let current = await h.manager.item(it.id)
        let held = try #require(current)
        #expect(held.state == .queued && held.note == "Waiting for Wi-Fi" && held.error == nil && held.offset == 1000)
        try await T.soon { h.fake.snapshot.deletes == 1 }
        #expect(h.fake.snapshot.deletedTokens == ["tok1"], "the grant is freed")
        // A download added meanwhile waits too.
        var other = T.request
        other.itemID = "e5f6"
        let added = await h.manager.enqueue(other)
        #expect(added.state == .queued && added.note == "Waiting for Wi-Fi")
        try await Task.sleep(for: .milliseconds(50))
        #expect(h.fake.snapshot.calls == 2 && h.fake.snapshot.creates == 1, "nothing is asked while held")
        #expect(h.sleeps.all.isEmpty, "a hold is not a failure")
        // The condition is back: both finish, by themselves.
        await h.manager.hold(nil)
        let done = try await T.until(h, it.id, .done)
        _ = try await T.until(h, added.id, .done)
        #expect(done.note == nil && done.error == nil)
        #expect(h.fake.snapshot.problems == [])
    }

    @Test func connectivityWakesTheBackoffAndResetsIt() async throws {
        // Two 502s in a row; the first back-off would last a minute.
        let asked = Recorder<Duration>()
        let h = try T.harness(sleep: { d in
            let first = asked.all.isEmpty
            asked.append(d)
            if first { try await Task.sleep(for: .seconds(60)) }
        }, hook: { $0 == 1 || $0 == 2 ? .status(502) : nil })
        let it = await h.manager.enqueue(T.request)
        try await T.soon { asked.all.count == 1 }
        await h.manager.connectivityRestored()
        _ = try await T.until(h, it.id, .done)
        // backoff(1) both times: without the reset the second would be backoff(2), 2 s.
        #expect(asked.all == [.seconds(1), .seconds(1)])
    }
}
#endif
