import Foundation
import OSLog
import FlickNet
import os

/// Severity as the desktop's ring shows it. OSLog has no trace level: it
/// is the "Everything" threshold that lets every entry through.
enum LogLevel: Int, Comparable, Sendable {
    case trace, debug, info, warn, error

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    /// `advanced.logLevel`: `info` (Normal), `debug` (Detailed), `trace` (Everything).
    init(detail: String) {
        self = switch detail {
        case "trace": .trace
        case "debug": .debug
        default: .info
        }
    }

    var name: String {
        switch self {
        case .trace: "TRACE"
        case .debug: "DEBUG"
        case .info: "INFO"
        case .warn: "WARN"
        case .error: "ERROR"
        }
    }
}

/// One line of the log (`LogEntry` of `app-types.ts`).
struct LogEntry: Identifiable, Equatable, Sendable {
    var seq: Int
    var time: Date
    var level: LogLevel
    /// The OSLog category: the desktop's `target`.
    var category: String
    var message: String
    var id: Int { seq }
}

/// The areas of the Diagnostics screen, by OSLog category (`areas` of `Debug.tsx`).
enum LogArea: CaseIterable, Hashable, Sendable {
    case all, decisions, player, engine, servers, capabilities, watch, library, cache

    var label: String {
        switch self {
        case .all: L("All")
        case .decisions: L("Decisions")
        case .player: L("Player")
        case .engine: L("Engine")
        case .servers: L("Servers")
        case .capabilities: L("Capabilities")
        case .watch: L("Watch")
        case .library: L("Library")
        case .cache: L("Cache")
        }
    }

    var categories: Set<String>? {
        switch self {
        case .all: nil
        case .decisions: ["playback"]
        case .player: ["avplayer", "airplay", "player"]
        case .engine: ["mpv"]
        case .servers: ["provider"]
        case .capabilities: ["capabilities"]
        case .watch: ["flicksync"]
        case .library: ["catalog"]
        case .cache: ["storage", "images"]
        }
    }

    func matches(_ category: String) -> Bool { categories?.contains(category) ?? true }
}

/// Reads Flick's own log of this run (D-C5-10): `OSLogStore` of the current
/// process, subsystem `com.seoloon.flick`.
struct LogReader: Sendable {
    static let subsystem = "com.seoloon.flick"
    /// Entries kept by the screen and entries it shows (the desktop's numbers).
    static let kept = 2000, displayed = 500

    private struct Cursor { var last = Date.distantPast; var seq = 0 }
    private let cursor = OSAllocatedUnfairLock(initialState: Cursor())

    /// What was logged since the previous call (all of the run, the first time).
    // shortcut: entries sharing the exact timestamp of the last one read are skipped; fine at microsecond resolution.
    func pull() -> [LogEntry] {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier) else { return [] }
        let from = cursor.withLock { $0.last }
        let predicate = NSPredicate(format: "subsystem == %@", Self.subsystem)
        guard let raw = try? store.getEntries(at: store.position(date: from), matching: predicate) else { return [] }
        var out: [LogEntry] = []
        for case let e as OSLogEntryLog in raw where e.date > from {
            out.append(LogEntry(seq: 0, time: e.date, level: Self.level(e.level), category: e.category, message: e.composedMessage))
        }
        let count = out.count, lastTime = out.last?.time
        let first = cursor.withLock { c in
            defer { c.seq += count; if let lastTime { c.last = lastTime } }
            return c.seq + 1
        }
        for i in out.indices { out[i].seq = first + i }
        return out
    }

    /// The 500 most recent entries at or above `detail`, newest first, with
    /// credentials masked: logs are copied into bug reports.
    static func shown(_ all: [LogEntry], area: LogArea, detail: String) -> [LogEntry] {
        let floor = LogLevel(detail: detail)
        return all.filter { area.matches($0.category) && $0.level >= floor }
            .suffix(displayed).reversed()
            .map { var e = $0; e.message = Redact.tokens(e.message); return e }
    }

    private static func level(_ l: OSLogEntryLog.Level) -> LogLevel {
        switch l {
        case .debug: .debug
        case .info, .undefined: .info
        case .notice: .warn
        case .error, .fault: .error
        @unknown default: .info
        }
    }
}
