import Foundation
import os
import FlickCore
import FlickNet

private let reportLog = Logger(subsystem: "com.seoloon.flick", category: "playback")

/// Sends playback reports (Start, Progress, Stop) to the server. Port of
/// `send_report` in `DESK/crates/player/src/session.rs`.
///
/// Each report goes in a detached task, so a slow or failing server never
/// holds the player. A failure is logged, redacted, and never stops playback
/// or the reports after it. Reports keep their order: each one waits for the
/// one before it to be answered, so a Stop never overtakes its Start.
@MainActor
public final class ProgressReporter {
    private var last: Task<Void, Never>?

    public init() {}

    @discardableResult
    public func send(_ report: PlaybackReport, to provider: any PlaybackProvider) -> Task<Void, Never> {
        let previous = last
        let task = Task.detached {
            await previous?.value
            do {
                try await provider.report(report)
                reportLog.debug("progress reported (\(report.kind.rawValue, privacy: .public)) position_ms=\(report.positionMs)")
            } catch {
                reportLog.warning("\(Self.failure(report.kind, error), privacy: .public)")
            }
        }
        last = task
        return task
    }

    /// The last report sent; it completes once every report before it has.
    public var pending: Task<Void, Never>? { last }

    /// Returns once every report sent so far has been answered.
    public func idle() async {
        while let task = last {
            await task.value
            if last == task { return }
        }
    }

    /// The log line of a failed report. Server errors can quote a URL, so
    /// the text goes through `Redact.tokens`.
    nonisolated static func failure(_ kind: ReportKind, _ error: any Error) -> String {
        "progress report failed (\(kind.rawValue)): \(Redact.tokens(String(describing: error)))"
    }
}
