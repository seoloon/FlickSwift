import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickPlayer

// `ProgressReporter`: `send_report` of `DESK/crates/player/src/session.rs`.
// Each report goes in a detached task; a failure is logged and never stops
// anything; reports keep their order.

private func report(_ kind: ReportKind, _ positionMs: Int, item: ItemRef) -> PlaybackReport {
    PlaybackReport(kind: kind, item: item, sourceID: "src", playSessionID: "ps", state: kind == .stop ? .stopped : .playing, positionMs: positionMs, durationMs: 60_000, delivery: .directPlay)
}

@MainActor
@Suite struct ProgressReporterTests {
    @Test func reportsReachTheProviderInOrder() async {
        let provider = FakeProvider()
        let item = ItemRef(server: provider.descriptor.id, key: "m")
        let reporter = ProgressReporter()
        // A slow server: every report would race the next one without the chain.
        provider.delay = .milliseconds(5)
        reporter.send(report(.start, 0, item: item), to: provider)
        reporter.send(report(.progress, 10_000, item: item), to: provider)
        reporter.send(report(.stop, 12_000, item: item), to: provider)
        await reporter.idle()
        #expect(provider.reports.map(\.kind) == [.start, .progress, .stop])
        #expect(provider.reports.map(\.positionMs) == [0, 10_000, 12_000])
    }

    @Test func aFailedReportIsLoggedRedactedAndTheNextOneStillGoes() async {
        let provider = FakeProvider()
        let item = ItemRef(server: provider.descriptor.id, key: "m")
        provider.error = .network("https://srv/Sessions/Playing?api_key=secret refused")
        let reporter = ProgressReporter()
        reporter.send(report(.start, 0, item: item), to: provider)
        await reporter.idle()
        provider.error = nil
        reporter.send(report(.stop, 5000, item: item), to: provider)
        await reporter.idle()
        #expect(provider.reports.map(\.kind) == [.start, .stop], "the failure did not stop the next report")
        let line = ProgressReporter.failure(.start, FlickError.network("https://srv/Sessions/Playing?api_key=secret refused"))
        #expect(!line.contains("secret"))
        #expect(line.contains("api_key=***"))
        #expect(line.hasPrefix("progress report failed (start)"))
    }
}
