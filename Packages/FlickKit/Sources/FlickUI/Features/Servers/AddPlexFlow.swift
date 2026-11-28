import Foundation
import Observation
import OSLog
import FlickCore
import FlickCatalog
import FlickProviders

/// Adding Plex servers (`AddPlex` in `Servers.tsx`): a PIN approved on
/// plex.tv in the browser, then the servers of the account to tick.
/// Flick never sees the Plex password.
@MainActor @Observable
final class AddPlexModel {
    enum Step: Hashable {
        case intro
        case waiting(code: String)
        case choosing
        case done
    }

    private(set) var step: Step = .intro
    private(set) var choices: [PlexServerChoice] = []
    /// Machine ids ticked.
    private(set) var picked: Set<String> = []
    private(set) var error: String?
    private(set) var isBusy = false
    /// The plex.tv page to approve the PIN on (also reachable from a button).
    private(set) var authURL: URL?
    #if DEBUG
    /// Debug builds only (`-FlickDemoServers fake`, the tvOS UI tests): the
    /// PIN screen at once, with a made-up code, no plex.tv and no browser.
    @ObservationIgnored var fake = false
    #endif

    /// No browser on tvOS: the code is typed on plex.tv/link from another device.
    static let platformOpensBrowser: Bool = {
        #if os(tvOS)
        false
        #else
        true
        #endif
    }()

    /// false: a short PIN, and `openURL` is never called.
    let opensBrowser: Bool

    @ObservationIgnored private let registry: ServerRegistry
    @ObservationIgnored private let pollInterval: Duration
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let openURL: @MainActor (URL) -> Void
    @ObservationIgnored private let onAdded: @MainActor () async -> Void
    @ObservationIgnored private var account: PlexAccount?
    @ObservationIgnored private var polling: PollHandle?
    @ObservationIgnored private let log = Logger(subsystem: "com.seoloon.flick", category: "servers")

    init(registry: ServerRegistry, opensBrowser: Bool = AddPlexModel.platformOpensBrowser, pollInterval: Duration = .milliseconds(2500),
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         openURL: @escaping @MainActor (URL) -> Void, onAdded: @escaping @MainActor () async -> Void) {
        self.registry = registry
        self.opensBrowser = opensBrowser
        self.pollInterval = pollInterval
        self.sleep = sleep
        self.openURL = openURL
        self.onAdded = onAdded
    }

    /// "Open Plex Sign-In": creates the PIN, opens plex.tv and waits for the approval.
    func start() async {
        guard !isBusy, step == .intro else { return }
        #if DEBUG
        if fake { return step = .waiting(code: "FLKD") }
        #endif
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            let pin = try await registry.plexAuth().startPin(strong: opensBrowser)
            authURL = pin.authURL
            step = .waiting(code: pin.code)
            if opensBrowser { openURL(pin.authURL) }
            poll(pinID: pin.id)
        } catch {
            self.error = errorText(error)
        }
    }

    /// "Get a new code" (tvOS PIN screen): drops the pending PIN and asks plex.tv for another.
    func newCode() async {
        stop()
        step = .intro
        await start()
    }

    /// The link on the PIN screen, for a browser that did not open.
    func reopenSignIn() {
        if opensBrowser, let authURL { openURL(authURL) }
    }

    private func poll(pinID: Int) {
        polling?.cancel()
        let (interval, sleep) = (pollInterval, sleep)
        polling = PollHandle(Task { [weak self] in
            while !Task.isCancelled {
                do { try await sleep(interval) } catch { return }
                guard !Task.isCancelled, let registry = self?.registry else { return }
                do {
                    let found = try await registry.pollPlexPin(id: pinID)
                    guard !Task.isCancelled, let self else { return }
                    if let found {
                        self.polling = nil
                        self.approved(found.account, found.choices)
                        return
                    }
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    self.polling = nil
                    self.step = .intro
                    self.error = errorText(error)
                    return
                }
            }
        })
    }

    private func approved(_ account: PlexAccount, _ choices: [PlexServerChoice]) {
        self.account = account
        self.choices = choices
        picked = Set(choices.filter { $0.url != nil }.map(\.machineID))
        step = .choosing
    }

    func toggle(_ choice: PlexServerChoice) {
        guard choice.url != nil else { return }
        if picked.contains(choice.machineID) { picked.remove(choice.machineID) } else { picked.insert(choice.machineID) }
    }

    func isPicked(_ choice: PlexServerChoice) -> Bool { picked.contains(choice.machineID) }

    var canAdd: Bool { !isBusy && !picked.isEmpty && step == .choosing }

    /// "Add N Server(s)".
    var addTitle: String { L("Add \(picked.count) Server\(picked.count == 1 ? "" : "s")") }

    func add() async {
        guard canAdd, let account else { return }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            let ids = choices.map(\.machineID).filter(picked.contains)
            _ = try await registry.addPlexServers(machineIDs: ids, account: account)
            step = .done
            await onAdded()
        } catch {
            self.error = errorText(error)
        }
    }

    /// The dialog closes: nothing keeps asking plex.tv.
    func stop() {
        polling?.cancel()
        polling = nil
    }
}
