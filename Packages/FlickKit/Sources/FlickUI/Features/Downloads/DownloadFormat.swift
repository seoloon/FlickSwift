#if !os(tvOS)
import Foundation
import FlickServer

/// What a download looks like to the user. Port of
/// `DESK/ui/src/features/downloads/format.ts`, sentences word for word.
enum DownloadFormat {
    private static let units = ["B", "KB", "MB", "GB", "TB"]

    /// 1536 -> "1.5 KB"; one decimal below 100, none above.
    static func bytes(_ n: UInt64) -> String {
        var v = Double(n)
        var u = 0
        while v >= 1024, u < units.count - 1 {
            v /= 1024
            u += 1
        }
        if v >= 100 || u == 0 { return "\(Int(v.rounded())) \(units[u])" }
        // Ties go up, as `toFixed(1)` does (1.25 -> 1.3).
        return String(format: "%.1f", (v * 10).rounded() / 10) + " \(units[u])"
    }

    /// "45 s", "12 min", "1 h 05". Whole seconds in, rounded up to what is worth reading.
    static func eta(_ secs: Double) -> String {
        let s = Int(max(1, secs.rounded(.up)))
        if s < 60 { return L("\(s) s") }
        let m = (s + 59) / 60
        if m < 60 { return L("\(m) min") }
        return L("\(m / 60) h \(String(format: "%02d", m % 60))")
    }

    /// Time left for one download, when it is moving and its size is known.
    static func remaining(_ d: DownloadItem) -> Double? {
        guard d.state == .active, let size = d.size, size > 0, let speed = d.speed, speed > 0 else { return nil }
        return Double(size > d.offset ? size - d.offset : 0) / Double(speed)
    }

    /// Time left for everything in the queue: the bytes still to fetch, at the speed the running
    /// downloads add up to. Nil while nothing is moving or a size is still unknown.
    static func totalRemaining(_ items: [DownloadItem]) -> Double? {
        let pending = items.filter { $0.state == .active || $0.state == .queued }
        let speed = items.reduce(UInt64(0)) { $0 + ($1.state == .active ? ($1.speed ?? 0) : 0) }
        if pending.isEmpty || speed == 0 || pending.contains(where: { ($0.size ?? 0) == 0 }) { return nil }
        let left = pending.reduce(UInt64(0)) { $0 + (($1.size ?? 0) > $1.offset ? ($1.size ?? 0) - $1.offset : 0) }
        return Double(left) / Double(speed)
    }

    /// Share of the file on disk, 0 to 100.
    static func percent(_ d: DownloadItem) -> Int {
        if d.state == .done { return 100 }
        guard let size = d.size, size > 0 else { return 0 }
        return min(100, Int(Double(d.offset) / Double(size) * 100))
    }

    /// The line under a download's title.
    static func state(_ d: DownloadItem) -> String {
        switch d.state {
        case .queued:
            return L("Waiting to start")
        case .active:
            if let note = d.note { return note }
            var text = d.size.map { L("\(bytes(d.offset)) of \(bytes($0))") } ?? L("Starting…")
            if let speed = d.speed, speed > 0 {
                text = L("\(text) · \(bytes(speed))/s")
                if let left = remaining(d) { text = L("\(text) · \(eta(left)) left") }
            }
            return text
        case .paused:
            let share = "\(percent(d)) %"
            return d.error ?? L("Paused · \(share)")
        case .failed:
            return d.error ?? L("Could not be downloaded")
        case .done:
            if d.missing { return L("The file is no longer there") }
            if let size = d.size, size > 0 { return L("Downloaded · \(bytes(size))") }
            return L("Downloaded")
        }
    }

    /// Running first, then waiting, paused, failed, finished (newest first inside each).
    static func sorted(_ items: [DownloadItem]) -> [DownloadItem] {
        func rank(_ s: DownloadState) -> Int {
            switch s {
            case .active: 0
            case .queued: 1
            case .paused: 2
            case .failed: 3
            case .done: 4
            }
        }
        return items.sorted { (rank($0.state), $1.createdMs) < (rank($1.state), $0.createdMs) }
    }
}
#endif
