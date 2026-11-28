#if !os(tvOS)
import Foundation
import OSLog
import FlickCore
import FlickNet
import FlickStorage

// The download manager: the resumable algorithm of the FlickDD guide
// (sections 4 to 8) for a queue of downloads. Port of
// `DESK/crates/flickdd/src/engine.rs`.
//
// * One worker task per active download; at most `maxActive` run at once,
//   the rest of the queue stays local (a grant is created just before its
//   download starts).
// * One request at a time per grant, segments of the server's `chunkBytes`,
//   always resumed from the local offset, never from what the server counted.
// * A segment is one `fetch` (D-C5-3): its body is written at the offset and
//   fsynced, then the offset advances and the record is saved (write first,
//   save second), so the saved offset never exceeds the bytes on disk; on
//   resume the partial file is truncated to it.
// * Failures are classified (guide, section 5): retried with full-jitter
//   back-off, a grant that died is recreated, and after `giveUp` failures
//   without a received byte the download is paused, not failed.
// * A hold (no Wi-Fi, Low Power Mode, heat: `DownloadConditions`, D-C5-6)
//   stops the workers and frees their grants; the queue waits, never fails.
// * At launch, each record is made to agree with its partial file again,
//   and a segment the background session finished meanwhile is appended.

/// The app side: where the server is, and where files go.
public protocol DownloadSource: Sendable {
    /// What a grant needs: the server and a Flick JWT with `downloads:create`.
    func connect() async throws(DownloadFailure) -> (link: DownloadLink, jwt: String)
    /// The downloads folder. Records name their files relative to it (D-C5-4).
    var directory: URL { get }
}

public enum DownloadEvent: Sendable {
    case changed(DownloadItem)
    case removed(String)
}

public actor DownloadManager {
    /// Downloads running at once. The server allows 10 grants per user, shared by all their devices.
    public static let maxActive = 3
    /// Consecutive failures without a received byte before a download is paused.
    static let giveUp = 8
    /// Consecutive `SOURCE_CHANGED` without a received byte before a download fails.
    static let maxChanges = 3
    /// How often progress reaches the UI.
    static let emitEvery: Duration = .milliseconds(250)
    /// How often a state change that does not save by itself reaches the disk.
    static let saveEvery: Duration = .seconds(1)
    static let document = "downloads.json"
    /// The error of a download refused with 403: the app hides downloads for this account (guide §3.5).
    public static let forbidden = FlickCode.dlRefused.suffix("This account is not allowed to download.")
    private static let log = Logger(subsystem: "com.seoloon.flick", category: "flickdd")

    private struct Slot {
        var item: DownloadItem
        var grant: Grant?
        var link: DownloadLink?
        /// Consecutive failures without a received byte.
        var fails = 0
        /// Consecutive `SOURCE_CHANGED` without a received byte.
        var changes = 0
        var task: Task<Void, Never>?
        /// The worker that owns this slot: a cancelled one that wakes up late never touches it.
        var run = 0
        var emitted: ContinuousClock.Instant?
        /// A back-off after a connection problem, which the network's return cuts short.
        var sleeper: Task<Void, Never>?
    }

    private enum Step { case more, done }
    private enum Flow { case proceed, stop }

    private let source: any DownloadSource
    private let transport: any SegmentTransport
    private let store: Store
    private let sleep: @Sendable (Duration) async throws -> Void
    private let unit: @Sendable () -> Double
    private let onEvent: @Sendable (DownloadEvent) -> Void
    private var slots: [Slot]
    private var saved = ContinuousClock.now
    private var runs = 0
    /// Why the queue waits (`DownloadConditions.hold`), nil when it may run.
    private var held: String?
    /// In the background, segments are as large as the server allows (D-C5-3).
    private var appActive = true

    /// Loads the saved downloads. Nothing runs until `start()`.
    public init(source: any DownloadSource, transport: any SegmentTransport, store: Store,
                sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                unit: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) },
                onEvent: @escaping @Sendable (DownloadEvent) -> Void) {
        self.source = source
        self.transport = transport
        self.store = store
        self.sleep = sleep
        self.unit = unit
        self.onEvent = onEvent
        var items = store.loadDocument(Self.document, default: [DownloadItem]())
        for i in items.indices {
            // A worker did not survive the restart: it is simply queued again.
            if items[i].state == .active { items[i].state = .queued }
            items[i].note = nil
            items[i].speed = nil
        }
        slots = items.map { Slot(item: $0) }
    }

    /// Resumes what was queued or running when the app last closed.
    public func start() {
        for i in slots.indices where slots[i].item.state != .done {
            recover(i)
        }
        // What the background session finished for a download removed or done since (up to 64 MiB each).
        transport.forgetPending(except: Set(slots.filter { $0.item.state != .done }.map(\.item.id)))
        persist()
        pump()
    }

    /// Holds the queue for `why` (shown as each download's note), or lets it run again
    /// with nil. Running downloads stop and free their grants; nothing fails.
    public func hold(_ why: String?) {
        guard why != held else { return }
        held = why
        for i in slots.indices where [.queued, .active].contains(slots[i].item.state) {
            if why != nil {
                stopWorker(i)
                slots[i].item.state = .queued
                slots[i].item.speed = nil
            } else {
                // The condition is back: it resumes alone, its back-off from zero.
                slots[i].fails = 0
            }
            slots[i].item.note = why
            changed(i, save: false)
        }
        persist()
        pump()
    }

    /// The network is back: back-offs after a connection problem end now, and start over from zero.
    public func connectivityRestored() {
        for i in slots.indices {
            slots[i].fails = 0
            slots[i].sleeper?.cancel()
        }
    }

    /// Whether the app is in front: in the background, a segment is the largest range the server allows.
    public func setAppActive(_ active: Bool) {
        appActive = active
    }

    /// The last byte of the next segment: `chunkBytes` while the app is active, the server's
    /// `maxRangeBytes` (never less) in the background, where the system spaces out the tasks.
    public static func segmentEnd(grant: Grant, offset: UInt64, appActive: Bool) -> UInt64 {
        let length = appActive ? grant.chunkBytes : max(grant.chunkBytes, grant.maxRangeBytes ?? grant.chunkBytes)
        // No `offset + length`: a hostile `chunk_bytes` near `UInt64.max` would overflow (callers keep `offset < size`).
        return offset + min(length, grant.size - offset) - 1
    }

    public func list() -> [DownloadItem] {
        slots.map { slot in
            var item = slot.item
            item.missing = fileGone(item)
            return item
        }
    }

    /// Adds a download. The same title already queued, running, paused or on disk is returned as is.
    public func enqueue(_ r: NewDownload) -> DownloadItem {
        if let found = slots.first(where: { $0.item.backend == r.backend && $0.item.itemID == r.itemID && $0.item.state != .failed })?.item {
            if !fileGone(found) { return found }
            // Downloaded once, deleted since: download it again.
            discard(found.id)
        }
        // A failed attempt at the same title is replaced by the new one.
        for id in slots.filter({ $0.item.backend == r.backend && $0.item.itemID == r.itemID }).map(\.item.id) {
            discard(id)
        }
        var item = DownloadItem(r, nowMs: Int64(Date().timeIntervalSince1970 * 1000))
        item.note = held
        slots.append(Slot(item: item))
        persist()
        emit(item)
        pump()
        return self.item(item.id) ?? item
    }

    public func item(_ id: String) -> DownloadItem? {
        slots.first { $0.item.id == id }?.item
    }

    /// Stops a download and frees its slot on the server; the partial file stays.
    public func pause(_ id: String) {
        if let i = index(id), [.queued, .active].contains(slots[i].item.state) {
            slots[i].item.state = .paused
            slots[i].item.error = nil
            slots[i].item.note = nil
            slots[i].item.speed = nil
            stopWorker(i)
            changed(i, save: true)
        }
        pump()
    }

    /// Queues a paused or failed download again.
    public func resume(_ id: String) {
        if let i = index(id), [.paused, .failed].contains(slots[i].item.state) {
            slots[i].item.state = .queued
            slots[i].item.error = nil
            slots[i].item.note = held
            slots[i].fails = 0
            slots[i].changes = 0
            changed(i, save: true)
        }
        pump()
    }

    /// Cancels an unfinished download (partial file deleted), or forgets a finished one
    /// (its file is deleted only when `deleteFile`).
    public func remove(_ id: String, deleteFile: Bool) {
        guard let item = discard(id) else { return }
        if deleteFile, let name = item.finalName {
            try? FileManager.default.removeItem(at: url(name))
        }
        pump()
    }

    /// Cancels everything and deletes every downloaded file.
    public func clear() {
        for id in slots.map(\.item.id) {
            remove(id, deleteFile: true)
        }
    }

    /// The finished file of a download, when it is there.
    public func fileURL(_ id: String) -> URL? {
        guard let item = self.item(id), item.state == .done, !fileGone(item), let name = item.finalName else { return nil }
        return url(name)
    }

    // MARK: Plumbing

    /// A name read from `downloads.json`, inside the downloads folder: made safe
    /// (no separator, no leading dot), so a tampered record never reaches another file.
    private func url(_ name: String) -> URL {
        source.directory.appending(component: DownloadFiles.sanitize(name))
    }

    private func fileGone(_ item: DownloadItem) -> Bool {
        guard item.state == .done else { return false }
        guard let name = item.finalName else { return true }
        return !FileManager.default.fileExists(atPath: url(name).path(percentEncoded: false))
    }

    private func index(_ id: String) -> Int? {
        slots.firstIndex { $0.item.id == id }
    }

    private func slot(_ id: String) -> Slot? {
        slots.first { $0.item.id == id }
    }

    /// Whether worker `run` may still act on download `id`: a pause, a removal or a
    /// newer worker took over otherwise.
    private func owns(_ id: String, _ run: Int) -> Bool {
        !Task.isCancelled && slot(id)?.run == run
    }

    /// Takes a download out of the queue and cleans up after it.
    @discardableResult
    private func discard(_ id: String) -> DownloadItem? {
        guard let i = index(id) else { return nil }
        stopWorker(i)
        let slot = slots.remove(at: i)
        if slot.item.state != .done {
            try? FileManager.default.removeItem(at: url(slot.item.tempName))
        }
        persist()
        onEvent(.removed(id))
        return slot.item
    }

    /// Cancels the worker and its request, and frees the grant on the server.
    private func stopWorker(_ i: Int) {
        slots[i].task?.cancel()
        slots[i].task = nil
        transport.cancel(download: slots[i].item.id)
        releaseLater(slots[i].link, slots[i].grant)
        slots[i].grant = nil
    }

    /// Tells the UI, and saves when asked (or when a second passed).
    private func changed(_ i: Int, save: Bool) {
        let now = ContinuousClock.now
        slots[i].emitted = now
        emit(slots[i].item)
        if save || now - saved >= Self.saveEvery { persist() }
    }

    private func update(_ id: String, save: Bool, _ change: (inout Slot) -> Void) {
        guard let i = index(id) else { return }
        change(&slots[i])
        changed(i, save: save)
    }

    private func emit(_ item: DownloadItem) {
        onEvent(.changed(item))
    }

    private func persist() {
        saved = ContinuousClock.now
        do throws(FlickError) {
            try store.saveDocument(slots.map(\.item), as: Self.document)
        } catch {
            Self.log.warning("could not save the downloads: \(error.message, privacy: .public)")
        }
    }

    /// Starts queued downloads while a slot is free.
    private func pump() {
        guard held == nil else { return }
        var running = slots.filter { $0.task != nil }.count
        var started: [DownloadItem] = []
        for i in slots.indices {
            guard running < Self.maxActive else { break }
            guard slots[i].task == nil, slots[i].item.state == .queued else { continue }
            slots[i].item.state = .active
            runs += 1
            let (id, run) = (slots[i].item.id, runs)
            slots[i].run = run
            // Set before the worker's first step can run: it starts after this turn of the actor.
            slots[i].task = Task { await self.worker(id, run: run) }
            running += 1
            started.append(slots[i].item)
        }
        for item in started { emit(item) }
        if !started.isEmpty { persist() }
    }

    private func releaseLater(_ link: DownloadLink?, _ grant: Grant?) {
        guard let link, let grant else { return }
        Task { await DownloadAPI.release(link, grant) }
    }

    /// Frees the current grant on the server, best effort.
    private func dropGrant(_ id: String) async {
        guard let i = index(id), let grant = slots[i].grant, let link = slots[i].link else { return }
        slots[i].grant = nil
        await DownloadAPI.release(link, grant)
    }

    private func fail(_ id: String, _ why: String) {
        update(id, save: true) {
            $0.item.state = .failed
            $0.item.error = why
            $0.item.note = nil
            $0.item.speed = nil
        }
    }

    private func pause(_ id: String, because why: String) {
        update(id, save: true) {
            $0.item.state = .paused
            $0.item.error = why
            $0.item.note = nil
            $0.item.speed = nil
        }
    }

    /// The partial file lost bytes (deleted, or cut by the system): start over
    /// rather than let the truncate to the offset extend it with zeros.
    private func keepsItsBytes(_ i: Int) -> Bool {
        let item = slots[i].item
        guard item.offset > 0, DownloadFiles.size(of: url(item.tempName)) < item.offset else { return true }
        slots[i].item.offset = 0
        changed(i, save: true)
        return false
    }

    /// After a kill, or a wake by the background session: the record and its partial file agree again.
    private func recover(_ i: Int) {
        let item = slots[i].item
        let temp = url(item.tempName)
        let onDisk = DownloadFiles.size(of: temp)
        if let size = item.size, item.offset == size, onDisk == 0, let name = renamed(item, size: size) {
            // A kill between the rename and the save in `finish`: the file is there under its final name.
            slots[i].item.state = .done
            slots[i].item.finalName = name
            slots[i].item.error = nil
            changed(i, save: false)
            return
        }
        if onDisk < item.offset {
            // Bytes were lost: start over rather than pad the file with zeros.
            slots[i].item.offset = 0
        } else if onDisk > item.offset, let handle = try? DownloadFiles.open(temp, at: item.offset) {
            // Bytes past the saved offset were never accounted for.
            try? handle.close()
        }
        // A background session may have written bytes the app never accounted for.
        let offset = slots[i].item.offset
        if let size = item.size, offset < size, let result = transport.pendingResult(download: item.id, offset: offset) {
            defer { try? FileManager.default.removeItem(at: result.body) }
            let range = result.response.value(forHTTPHeaderField: "Content-Range").flatMap(DownloadAPI.parseContentRange)
            if result.response.statusCode == 206, let range, range.0 == offset, range.2 == size,
               let written = try? Self.write(result.body, limit: min(result.bytes, size - offset), to: temp, at: offset) {
                slots[i].item.offset = offset + written
            }
        }
        if slots[i].item != item { changed(i, save: false) }
    }

    /// The final name `finish` gives `item`, when a file of its size is there and no other record has it.
    private func renamed(_ item: DownloadItem, size: UInt64) -> String? {
        guard let filename = item.filename else { return nil }
        let name = DownloadFiles.mediaFilename(filename)
        guard DownloadFiles.size(of: url(name)) == size, !slots.contains(where: { $0.item.finalName == name }) else { return nil }
        return name
    }

    // MARK: Worker

    private func worker(_ id: String, run: Int) async {
        while owns(id, run), slot(id)?.item.state == .active {
            do throws(DownloadFailure) {
                if try await step(id, run) == .done { break }
            } catch {
                if await onError(id, run, error) == .stop { break }
            }
        }
        guard owns(id, run) else { return }
        // Nothing of it is in flight now; this also tells a background wake that it is settled.
        transport.cancel(download: id)
        // Whatever ended the loop, the slot on the server is not needed any more.
        await dropGrant(id)
        guard owns(id, run), let i = index(id) else { return }
        slots[i].task = nil
        slots[i].item.speed = nil
        changed(i, save: false)
        pump()
    }

    private func step(_ id: String, _ run: Int) async throws(DownloadFailure) -> Step {
        guard let first = slot(id) else { return .done }
        if first.grant == nil {
            try await create(id, run)
            guard owns(id, run) else { return .done }
        }
        guard let s = slot(id), let grant = s.grant else { return .done }
        if s.item.offset >= grant.size {
            return try await finish(id, run)
        }
        try await segment(id, run)
        return .more
    }

    /// Asks for a grant. If the file's size or ETag differ from the previous grant's, it changed:
    /// the partial file is dropped and the download starts over.
    private func create(_ id: String, _ run: Int) async throws(DownloadFailure) {
        guard let item = slot(id)?.item else { return }
        let (link, jwt) = try await source.connect()
        guard owns(id, run) else { return }
        let grant = try await DownloadAPI.create(link, jwt: jwt, backend: item.backend, itemID: item.itemID, title: item.title, kind: item.kind)
        guard owns(id, run), let i = index(id) else {
            // Paused or removed while the grant was being made: it is not needed.
            releaseLater(link, grant)
            return
        }
        let current = slots[i].item
        var changed = false
        if let size = current.size, let etag = current.etag {
            changed = size != grant.size || etag != grant.etag
        }
        let temp = url(current.tempName)
        let lost = current.offset > 0 && DownloadFiles.size(of: temp) < current.offset
        if changed || lost {
            try? FileManager.default.removeItem(at: temp)
            slots[i].item.offset = 0
        }
        slots[i].item.size = grant.size
        slots[i].item.etag = grant.etag
        slots[i].item.filename = grant.filename
        slots[i].item.mime = grant.mime.isEmpty ? nil : grant.mime
        slots[i].item.error = nil
        slots[i].item.note = nil
        slots[i].grant = grant
        slots[i].link = link
        self.changed(i, save: true)
    }

    /// One segment (`segmentEnd`), written to the partial file.
    private func segment(_ id: String, _ run: Int) async throws(DownloadFailure) {
        guard let i = index(id), let grant = slots[i].grant, let link = slots[i].link else { return }
        _ = keepsItsBytes(i)
        let offset = slots[i].item.offset
        let temp = url(slots[i].item.tempName)
        let end = Self.segmentEnd(grant: grant, offset: offset, appActive: appActive)
        let request = try DownloadAPI.segmentRequest(link, grant, offset: offset, end: end)
        let began = ContinuousClock.now
        let result = try await transport.fetch(request, download: id, offset: offset)
        defer { try? FileManager.default.removeItem(at: result.body) }
        guard owns(id, run), let j = index(id), slots[j].item.offset == offset, keepsItsBytes(j) else { return }
        let status = result.response.statusCode
        // Only an error's body is read: a 200 is the whole file.
        let errorBody: Data? = status == 200 || status == 206 ? nil : (try? Data(contentsOf: result.body))
        let want = try DownloadAPI.check(result.response, body: errorBody, grant: grant, offset: offset)
        let written: UInt64
        do {
            // Never past the end of the file, whatever the server sends.
            // shortcut: the copy and fsync run on the actor (a segment is at most 64 MiB), so other
            // calls wait meanwhile; move them off the actor if the UI ever stalls on them.
            written = try Self.write(result.body, limit: min(result.bytes, grant.size - offset), to: temp, at: offset)
        } catch {
            throw .disk(error.localizedDescription)
        }
        let seconds: Double = (ContinuousClock.now - began) / Duration.seconds(1)
        guard let k = index(id) else { return }
        slots[k].item.offset = offset + written
        if written > 0 {
            if seconds > 0 {
                let now = UInt64(Double(written) / seconds)
                slots[k].item.speed = slots[k].item.speed.map { ($0 + now * 2) / 3 } ?? now
            }
            // Any received byte ends the failure streaks.
            slots[k].item.note = nil
            slots[k].fails = 0
            slots[k].changes = 0
        }
        // The bytes are fsynced: the record follows (guide §4, step 2.4). The UI hears at most every 250 ms.
        let now = ContinuousClock.now
        if slots[k].emitted.map({ now - $0 >= Self.emitEvery }) ?? true {
            slots[k].emitted = now
            emit(slots[k].item)
        }
        persist()
        // An empty answer is a short segment too: it waits its back-off instead of spinning.
        if written < want || written == 0 { throw .cutShort }
    }

    /// Copies at most `limit` bytes of `body` into the partial file at `offset`,
    /// then fsyncs it. Returns the bytes written.
    private static func write(_ body: URL, limit: UInt64, to temp: URL, at offset: UInt64) throws -> UInt64 {
        let input = try FileHandle(forReadingFrom: body)
        defer { try? input.close() }
        let output = try DownloadFiles.open(temp, at: offset)
        defer { try? output.close() }
        var written: UInt64 = 0
        while written < limit {
            guard let chunk = try input.read(upToCount: Int(min(limit - written, 1 << 20))), !chunk.isEmpty else { break }
            try output.write(contentsOf: chunk)
            written += UInt64(chunk.count)
        }
        try output.synchronize()
        return written
    }

    /// Every byte is here: check the size, rename the partial file to its final name.
    private func finish(_ id: String, _ run: Int) async throws(DownloadFailure) -> Step {
        guard let s = slot(id), let grant = s.grant else { return .done }
        let temp = url(s.item.tempName)
        if DownloadFiles.size(of: temp) != grant.size {
            // Not the file we think we have: start over.
            await dropGrant(id)
            guard owns(id, run) else { return .done }
            try? FileManager.default.removeItem(at: temp)
            update(id, save: true) { $0.item.offset = 0 }
            throw .network("the downloaded file has the wrong size")
        }
        let target = DownloadFiles.uniqueURL(in: source.directory, name: DownloadFiles.mediaFilename(grant.filename))
        // A kill between this rename and the save below is found again by `recover` (first name only).
        do {
            try FileManager.default.moveItem(at: temp, to: target)
        } catch {
            throw .disk(error.localizedDescription)
        }
        update(id, save: true) {
            $0.item.state = .done
            $0.item.offset = grant.size
            $0.item.finalName = target.lastPathComponent
            $0.item.error = nil
            $0.item.note = nil
            $0.item.speed = nil
        }
        return .done
    }

    /// Section 5 of the guide: what each failure means.
    private func onError(_ id: String, _ run: Int, _ f: DownloadFailure) async -> Flow {
        guard owns(id, run) else { return .stop }
        if case .disk = f {
            // A file system message can name the partial file, hence the download id.
            Self.log.warning("a download step failed: \(f.description, privacy: .private)")
        } else {
            Self.log.warning("a download step failed: \(Redact.tokens(f.description), privacy: .public)")
        }
        switch f {
        case .notConfigured:
            pause(id, because: Self.describe(f))
            return .stop
        case .disk(let m):
            pause(id, because: FlickCode.dlDisk.suffix("Flick cannot write the file: \(m). Free some space or check the folder, then resume."))
            return .stop
        default:
            break
        }
        // Queueing, not failing: another device holds the slots, or the server is busy.
        if f.status == 429, f.code == "TOO_MANY_DOWNLOADS" {
            let fails = slot(id)?.fails ?? 0
            await wait(id, run, backoff(min(fails + 3, 6)), "Waiting for a free download slot on the server")
            return .proceed
        }
        guard let s = slot(id) else { return .stop }
        let (hadGrant, offset, size) = (s.grant != nil, s.item.offset, s.item.size)
        switch f.status {
        case 403:
            fail(id, Self.forbidden)
            return .stop
        case 400:
            fail(id, FlickCode.dlRefused.suffix("The server cannot download this title (it may be empty)."))
            return .stop
        case 503:
            fail(id, FlickCode.dlMediaServer.suffix("The Flick Server is not connected to this kind of media server."))
            return .stop
        case 404 where !hadGrant:
            fail(id, FlickCode.dlRefused.suffix("Downloads are not available on this server, or the title is gone."))
            return .stop
        case 409:
            // The file changed: nothing already downloaded is worth keeping.
            await dropGrant(id)
            guard owns(id, run), let i = index(id) else { return .stop }
            try? FileManager.default.removeItem(at: url(slots[i].item.tempName))
            slots[i].item.offset = 0
            slots[i].item.size = nil
            slots[i].item.etag = nil
            slots[i].changes += 1
            let changes = slots[i].changes
            changed(i, save: true)
            if changes >= Self.maxChanges {
                fail(id, FlickCode.dlChanged.suffix("The file keeps changing on the server."))
                return .stop
            }
        case 401, 404:
            // The grant is gone: the next step creates another and resumes at the local offset.
            update(id, save: false) { $0.grant = nil }
        case _ where f.code == "QUOTA_EXCEEDED":
            // The grant is spent: same as a dead one.
            update(id, save: false) { $0.grant = nil }
        case 416:
            if let size, offset >= size { return .proceed }
            await dropGrant(id)
        default:
            break
        }
        guard owns(id, run), let i = index(id) else { return .stop }
        // Recreating a grant counts too: an item whose grant dies at once must not spin on create.
        slots[i].fails += 1
        let fails = slots[i].fails
        if fails >= Self.giveUp {
            await dropGrant(id)
            guard owns(id, run) else { return .stop }
            pause(id, because: "\(Self.describe(f)) Resume it when the connection is back.")
            return .stop
        }
        var retryAfter = Duration.zero
        if case .http(_, _, let seconds?) = f { retryAfter = .seconds(seconds) }
        // The network's return cuts the wait short, never a server's Retry-After.
        await wait(id, run, max(backoff(fails), retryAfter), "Connection problem, retrying", wakeable: retryAfter == .zero)
        return .proceed
    }

    private func backoff(_ n: Int) -> Duration {
        DownloadBackoff.delay(failures: n, unit: unit())
    }

    private func wait(_ id: String, _ run: Int, _ d: Duration, _ why: String, wakeable: Bool = false) async {
        let note = "\(why) (\(max(1, d.components.seconds)) s)"
        let sleep = self.sleep
        let sleeper = Task { _ = try? await sleep(d) }
        update(id, save: false) {
            $0.item.note = note
            $0.item.speed = nil
            if wakeable { $0.sleeper = sleeper }
        }
        await withTaskCancellationHandler { await sleeper.value } onCancel: { sleeper.cancel() }
        guard owns(id, run) else { return }
        update(id, save: false) {
            $0.item.note = nil
            $0.sleeper = nil
        }
    }

    /// A sentence for the user about why a download keeps failing.
    static func describe(_ f: DownloadFailure) -> String {
        switch f {
        case .http(401, _, _): FlickCode.dlDevice.suffix("The server did not accept this device.")
        case .http(429, "RATE_LIMITED", _): FlickCode.dlSlow.suffix("The server asked to slow down.")
        case .http(502, _, _): FlickCode.dlMediaServer.suffix("The media server did not answer the Flick server.")
        case .http(let status, _, _) where status >= 500: FlickCode.dlServer.suffix("The server had a problem.")
        case .http: FlickCode.dlRefused.suffix("The server refused the download.")
        case .network, .stalled, .cutShort: FlickCode.dlUnstable.suffix("The connection to the server is unstable.")
        case .notConfigured(let m): FlickCode.dlNotConfigured.suffix(m)
        case .disk(let m): FlickCode.dlDisk.suffix(m)
        }
    }
}
#endif
