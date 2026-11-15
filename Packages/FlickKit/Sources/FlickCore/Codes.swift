// Every error code a person can be shown, with what it means and how to get
// past it. Port of `DESK/crates/core/src/codes.rs`: add a code here, in the
// table, never elsewhere.
//
// A code reads `FLK-<AREA>-<NNN>`. It is shown after the message, so that
// "FLK-NET-001" is enough to know what happened.

/// One documented error.
public struct Code: Hashable, Sendable {
    public let id: String
    public let area: String
    /// What happened, for the person who reads the code in a bug report.
    public let meaning: String
    /// What the person can do about it; empty when nothing but retrying helps.
    public let fix: String

    public init(id: String, area: String, meaning: String, fix: String) {
        self.id = id
        self.area = area
        self.meaning = meaning
        self.fix = fix
    }

    /// `text` followed by the code, for messages shown as they are (a download's status line).
    public func suffix(_ text: String) -> String {
        "\(text.trimmingTrailingWhitespace()) (\(id))"
    }

    /// `text` with this code attached, as carried inside a `FlickError`'s message.
    public func tag(_ text: String) -> String {
        "[\(id)] \(text)"
    }
}

/// The table of codes, its areas, and the rules that read a tagged message.
public enum FlickCode {
    /// The code at the start of a message built with `Code.tag`, and the message without it.
    public static func splitTag(_ text: String) -> (code: String?, message: String) {
        guard text.hasPrefix("[FLK-") else { return (nil, text) }
        let rest = text.dropFirst(5)
        guard let close = rest.range(of: "] ") else { return (nil, text) }
        return ("FLK-" + rest[..<close.lowerBound], String(rest[close.upperBound...]))
    }

    /// The code an error of a given kind gets when its site names none.
    public static func fallback(_ kind: String) -> Code {
        switch kind {
        case "network": netOther
        case "unauthorized": authRejected
        case "forbidden": authForbidden
        case "notFound": srvNotFound
        case "unsupported": srvUnsupported
        case "protocol": netBadAnswer
        case "invalid": genInvalid
        case "storage": stoOther
        case "playback": playOther
        case "wrongPin": profWrongPin
        case "pinLocked": profLocked
        default: genOther
        }
    }

    /// The areas, in the order of the document, with their titles.
    public static let areas: [(area: String, title: String)] = [
        ("GEN", "General"),
        ("NET", "Network and servers' answers"),
        ("AUTH", "Sign-in and permissions"),
        ("SRV", "Servers and libraries"),
        ("PLAY", "Playback decisions"),
        ("PLR", "Player engine"),
        ("DL", "Downloads and offline"),
        ("SYNC", "Watch together"),
        ("LINK", "Flick Server invitation links"),
        ("CAST", "Casting"),
        ("PROF", "Profiles and PINs"),
        ("STO", "Storage and credentials"),
        ("IMG", "Pictures"),
        ("UPD", "Updates"),
        ("SYS", "Window and system"),
        ("UI", "Screens"),
    ]

    // MARK: General
    public static let genOther = Code(id: "FLK-GEN-000", area: "GEN", meaning: "Something unexpected went wrong and no more specific code applies.", fix: "Try again. If it keeps happening, report the code with the log (Settings › Advanced).")
    public static let genInvalid = Code(id: "FLK-GEN-001", area: "GEN", meaning: "Flick was asked something that does not make sense (a missing or malformed value).", fix: "Check what you entered and try again.")

    // MARK: Network
    public static let netOther = Code(id: "FLK-NET-000", area: "NET", meaning: "A network problem with no more specific cause.", fix: "Check your connection and try again.")
    public static let netUnreachable = Code(id: "FLK-NET-001", area: "NET", meaning: "The server could not be reached (nothing answered at that address).", fix: "Check the server is on and the address is right; make sure this computer is on the same network or has internet.")
    public static let netTimeout = Code(id: "FLK-NET-002", area: "NET", meaning: "The server took too long to answer.", fix: "Try again; if the server is slow or far away, raise the request timeout in Settings › Network.")
    public static let netTLS = Code(id: "FLK-NET-003", area: "NET", meaning: "The secure connection (HTTPS certificate) could not be trusted.", fix: "Check the address uses the right host name. For a server with a self-signed certificate, allow it in Settings › Network.")
    public static let netServerError = Code(id: "FLK-NET-004", area: "NET", meaning: "The server answered with an internal error (HTTP 5xx).", fix: "Wait a moment and try again; check the server's own logs if it persists.")
    public static let netBadAnswer = Code(id: "FLK-NET-005", area: "NET", meaning: "The server answered with something Flick does not understand.", fix: "Make sure the server is up to date and is the kind (Jellyfin, Plex) you added.")
    public static let netProxy = Code(id: "FLK-NET-006", area: "NET", meaning: "The proxy address in the settings is not valid.", fix: "Fix or clear the proxy in Settings › Network.")
    public static let netClient = Code(id: "FLK-NET-007", area: "NET", meaning: "Flick could not set up its network connection with the current settings.", fix: "Review Settings › Network, or reset them.")
    public static let netAddress = Code(id: "FLK-NET-008", area: "NET", meaning: "A server address could not be built from what was given.", fix: "Check the address of the server.")
    /// Apple only: App Transport Security refused a plain-HTTP connection (no desktop counterpart).
    public static let netInsecure = Code(id: "FLK-NET-009", area: "NET", meaning: "The system refused a plain-HTTP (unencrypted) connection to the server.", fix: "Use the server's https:// address, or report it: Flick is meant to allow http:// servers.")

    // MARK: Sign-in
    public static let authRejected = Code(id: "FLK-AUTH-001", area: "AUTH", meaning: "The server refused the saved credentials (wrong password, revoked or expired session).", fix: "Sign in to the server again from Settings › Servers.")
    public static let authForbidden = Code(id: "FLK-AUTH-002", area: "AUTH", meaning: "The server knows you but does not allow this action.", fix: "Ask the server's owner for the permission, or use another account.")
    public static let authQuickConnect = Code(id: "FLK-AUTH-003", area: "AUTH", meaning: "Quick Connect is turned off on the Jellyfin server.", fix: "Sign in with a user name and password, or enable Quick Connect in the Jellyfin dashboard.")
    public static let authPlaybackDenied = Code(id: "FLK-AUTH-004", area: "AUTH", meaning: "The server does not allow this account to play media.", fix: "Ask the server's owner to enable playback for the account.")
    public static let authPlexAccount = Code(id: "FLK-AUTH-005", area: "AUTH", meaning: "A Plex account sign-in is needed for this and none is saved.", fix: "Sign in to plex.tv from Settings › Servers.")
    public static let authNotAdmin = Code(id: "FLK-AUTH-006", area: "AUTH", meaning: "The account is not an administrator of this server.", fix: "Use an administrator account for these settings.")
    public static let authAirPlayPairing = Code(id: "FLK-AUTH-007", area: "AUTH", meaning: "The AirPlay device asks for a PIN (or no longer recognises this computer).", fix: "Enter the code shown on the TV; it is asked once, then remembered.")
    public static let authAirPlayWrongPin = Code(id: "FLK-AUTH-008", area: "AUTH", meaning: "The PIN typed is not the one the AirPlay device shows.", fix: "Read the code on the TV again and retry.")

    // MARK: Servers and libraries
    public static let srvNotFound = Code(id: "FLK-SRV-000", area: "SRV", meaning: "What was asked for is not on the server (deleted, moved, or an id that is no longer valid).", fix: "Refresh the library; if it is gone from the server, there is nothing to do.")
    public static let srvUnsupported = Code(id: "FLK-SRV-001", area: "SRV", meaning: "The server (or this kind of server) does not offer that feature.", fix: "")
    public static let srvNotJellyfin = Code(id: "FLK-SRV-002", area: "SRV", meaning: "The address answered, but it is not a Jellyfin server.", fix: "Check the address and port; for a reverse proxy, include its path.")
    public static let srvNotConnected = Code(id: "FLK-SRV-003", area: "SRV", meaning: "The server is in the list but not connected right now.", fix: "Open Settings › Servers and reconnect it.")
    public static let srvForeignItem = Code(id: "FLK-SRV-004", area: "SRV", meaning: "An item was asked from a server it does not belong to.", fix: "Reopen the title from its own server's library.")
    public static let srvPlexNoRoute = Code(id: "FLK-SRV-005", area: "SRV", meaning: "None of the Plex server's addresses can be reached from this network.", fix: "Check the server is on and remote access is enabled, or join its network.")
    public static let srvTMDBKey = Code(id: "FLK-SRV-006", area: "SRV", meaning: "The TMDB key is not a valid v3 key or v4 token.", fix: "Copy the key again from your TMDB account settings.")
    public static let srvNoParent = Code(id: "FLK-SRV-007", area: "SRV", meaning: "A library to browse was not given.", fix: "")
    public static let srvBadSection = Code(id: "FLK-SRV-008", area: "SRV", meaning: "The Plex library section id is not valid.", fix: "")
    public static let srvPlexItem = Code(id: "FLK-SRV-009", area: "SRV", meaning: "The Plex item does not exist (any more).", fix: "Refresh the library.")
    public static let srvWatchlistAccount = Code(id: "FLK-SRV-010", area: "SRV", meaning: "The saved plex.tv sign-in belongs to another account than this server's.", fix: "Sign in to plex.tv again with the right account.")
    public static let srvPlexCatalogue = Code(id: "FLK-SRV-012", area: "SRV", meaning: "The title is not in the Plex catalogue, so it cannot be favourited or watchlisted.", fix: "")

    // MARK: Playback decisions
    public static let playOther = Code(id: "FLK-PLAY-000", area: "PLAY", meaning: "Playback could not start for a reason with no more specific code.", fix: "Try again, or try another version of the title.")
    public static let playNoVersion = Code(id: "FLK-PLAY-001", area: "PLAY", meaning: "The server returned no playable version of the title.", fix: "Check the file exists and plays on the server; ask the server to rescan.")
    public static let playRefused = Code(id: "FLK-PLAY-002", area: "PLAY", meaning: "The server refused to start the playback.", fix: "Check the server's playback settings and the account's rights.")
    public static let playNoStream = Code(id: "FLK-PLAY-003", area: "PLAY", meaning: "The server offered no stream address for the title.", fix: "Allow transcoding or Direct Stream in Settings › Playback, then retry.")
    public static let playNoPart = Code(id: "FLK-PLAY-004", area: "PLAY", meaning: "The Plex media has no playable file part.", fix: "Rescan the library on the Plex server.")
    public static let playBlocked = Code(id: "FLK-PLAY-005", area: "PLAY", meaning: "Flick found no way to play this file on this computer with the current settings.", fix: "The message lists why; allow transcoding in Settings › Playback or pick another version.")
    public static let playNothing = Code(id: "FLK-PLAY-006", area: "PLAY", meaning: "An action needed something to be playing and nothing was.", fix: "")
    public static let playVersionGone = Code(id: "FLK-PLAY-007", area: "PLAY", meaning: "The chosen version of the title is not on the server any more.", fix: "Reopen the title and choose a version again.")

    // MARK: Player engine
    public static let plrNotFound = Code(id: "FLK-PLR-001", area: "PLR", meaning: "The video engine (libmpv) was not found or could not be loaded.", fix: "Reinstall Flick; if you build it yourself, put libmpv next to the app.")
    public static let plrInit = Code(id: "FLK-PLR-002", area: "PLR", meaning: "The video engine failed to start.", fix: "Restart Flick; check the log for the engine's reason.")
    public static let plrNotRunning = Code(id: "FLK-PLR-003", area: "PLR", meaning: "The video engine is not running.", fix: "Restart Flick.")
    public static let plrCommand = Code(id: "FLK-PLR-004", area: "PLR", meaning: "The video engine rejected a command or could not open the file.", fix: "Try again; the message gives the engine's reason (file unreadable, format unsupported…).")
    public static let plrVersion = Code(id: "FLK-PLR-005", area: "PLR", meaning: "The libmpv on this computer is too old or too new for Flick.", fix: "Use the libmpv shipped with Flick.")
    public static let plrMedia = Code(id: "FLK-PLR-006", area: "PLR", meaning: "The video engine could not play the file (unsupported or damaged).", fix: "Try another version of the title; enable server transcoding in Settings › Playback.")
    public static let plrNative = Code(id: "FLK-PLR-007", area: "PLR", meaning: "The system player could not open the stream.", fix: "Try again; Flick falls back to its own video engine when it can. Try another version of the title if it keeps failing.")
    public static let plrPiPUnavailable = Code(id: "FLK-PLR-008", area: "PLR", meaning: "Picture in Picture is not available for this playback.", fix: "Use a version of the title the system player can open, or keep watching full screen.")

    // MARK: Downloads
    public static let dlNotConfigured = Code(id: "FLK-DL-001", area: "DL", meaning: "Downloads need a Flick Server invitation link and none is saved.", fix: "Add the link in Settings › Flick Server.")
    public static let dlKind = Code(id: "FLK-DL-002", area: "DL", meaning: "Only movies and episodes can be downloaded.", fix: "")
    public static let dlNothing = Code(id: "FLK-DL-003", area: "DL", meaning: "There was nothing to download in the chosen item.", fix: "")
    public static let dlDisk = Code(id: "FLK-DL-004", area: "DL", meaning: "Flick cannot write the downloaded file (disk full, folder missing or not allowed).", fix: "Free some space or fix the folder's permissions, then resume the download.")
    public static let dlKey = Code(id: "FLK-DL-005", area: "DL", meaning: "The key that protects downloaded files cannot be read from the credential store.", fix: "Unlock the keychain/credential manager and retry. If it was erased, downloads made before cannot be played: download them again.")
    public static let dlGone = Code(id: "FLK-DL-006", area: "DL", meaning: "The download is no longer on this computer.", fix: "Download it again.")
    public static let dlRefused = Code(id: "FLK-DL-007", area: "DL", meaning: "The Flick Server refused the download.", fix: "Check the invitation link and the server's download settings.")
    public static let dlUnstable = Code(id: "FLK-DL-008", area: "DL", meaning: "The connection to the Flick Server keeps failing; the download is paused.", fix: "Check your connection and resume.")
    public static let dlDevice = Code(id: "FLK-DL-009", area: "DL", meaning: "The Flick Server did not accept this device.", fix: "Add the invitation link again in Settings › Flick Server.")
    public static let dlSlow = Code(id: "FLK-DL-010", area: "DL", meaning: "The Flick Server asked to slow down.", fix: "Wait; the download retries by itself.")
    public static let dlMediaServer = Code(id: "FLK-DL-011", area: "DL", meaning: "The media server behind the Flick Server did not answer.", fix: "Check the Jellyfin/Plex server is running.")
    public static let dlServer = Code(id: "FLK-DL-012", area: "DL", meaning: "The Flick Server had a problem.", fix: "Wait and resume.")
    public static let dlNoDetails = Code(id: "FLK-DL-013", area: "DL", meaning: "The saved details of the download are missing.", fix: "Remove the download and download it again.")
    public static let dlPath = Code(id: "FLK-DL-014", area: "DL", meaning: "The downloaded file's path cannot be opened.", fix: "Remove the download and download it again.")
    public static let dlRelay = Code(id: "FLK-DL-015", area: "DL", meaning: "Flick could not open its local reader for protected downloads.", fix: "Restart Flick; check that no security software blocks local connections.")
    public static let dlChanged = Code(id: "FLK-DL-016", area: "DL", meaning: "The file on the server changed or arrived with the wrong size; the download restarts.", fix: "")
    public static let dlOpenFolder = Code(id: "FLK-DL-017", area: "DL", meaning: "The downloads folder could not be opened.", fix: "")
    public static let dlBadID = Code(id: "FLK-DL-018", area: "DL", meaning: "A download id is not valid.", fix: "")
    public static let dlServerGone = Code(id: "FLK-DL-019", area: "DL", meaning: "The server of this title is no longer in Flick.", fix: "Add the server again in Settings › Servers.")

    // MARK: Watch together
    public static let syncOther = Code(id: "FLK-SYNC-000", area: "SYNC", meaning: "Something went wrong with the watch room.", fix: "Leave and rejoin the room.")
    public static let syncOnlyHostMedia = Code(id: "FLK-SYNC-001", area: "SYNC", meaning: "Only the host can choose what the room watches.", fix: "Ask the host.")
    public static let syncControlDenied = Code(id: "FLK-SYNC-002", area: "SYNC", meaning: "Only the host can control playback in this room.", fix: "Ask the host to allow guests to control playback.")
    public static let syncRoomNotFound = Code(id: "FLK-SYNC-003", area: "SYNC", meaning: "The room does not exist (any more).", fix: "Ask for a new code.")
    public static let syncRoomFull = Code(id: "FLK-SYNC-004", area: "SYNC", meaning: "The room is full.", fix: "Ask the host to make room.")
    public static let syncRoomClosed = Code(id: "FLK-SYNC-005", area: "SYNC", meaning: "The host closed the room.", fix: "")
    public static let syncInvalidMedia = Code(id: "FLK-SYNC-006", area: "SYNC", meaning: "The host picked something Flick cannot share.", fix: "Pick a movie or an episode.")
    public static let syncSession = Code(id: "FLK-SYNC-007", area: "SYNC", meaning: "The sign-in to the FlickSync server expired.", fix: "Try again; check the Flick Server link in Settings.")
    public static let syncSlowDown = Code(id: "FLK-SYNC-008", area: "SYNC", meaning: "Too many requests in a short time.", fix: "Wait a few seconds.")
    public static let syncChatOff = Code(id: "FLK-SYNC-009", area: "SYNC", meaning: "Chat is turned off in this room.", fix: "")
    public static let syncVersion = Code(id: "FLK-SYNC-010", area: "SYNC", meaning: "This Flick version and the FlickSync server do not speak the same protocol version.", fix: "Update Flick or the server.")
    public static let syncUnavailable = Code(id: "FLK-SYNC-011", area: "SYNC", meaning: "Watch together is not reachable right now.", fix: "Check the Flick Server is up and your connection works.")
    public static let syncMediaUnavailable = Code(id: "FLK-SYNC-012", area: "SYNC", meaning: "The title is not available on your connected server.", fix: "Add the server that has it, or watch something else.")
    public static let syncNotConfigured = Code(id: "FLK-SYNC-013", area: "SYNC", meaning: "Watch together is not set up.", fix: "Add the Flick Server link in Settings › Flick Server.")
    public static let syncNoRoom = Code(id: "FLK-SYNC-014", area: "SYNC", meaning: "An action needed a room and you are not in one.", fix: "Join or create a room.")
    public static let syncKind = Code(id: "FLK-SYNC-015", area: "SYNC", meaning: "Only movies and episodes can be watched together.", fix: "")
    public static let syncDisconnected = Code(id: "FLK-SYNC-017", area: "SYNC", meaning: "The connection to the room was lost.", fix: "Rejoin the room.")

    // MARK: Invitation links
    public static let linkNotInvitation = Code(id: "FLK-LINK-001", area: "LINK", meaning: "The text is not a Flick Server invitation link.", fix: "Copy the link from the Flick Server again.")
    public static let linkNewer = Code(id: "FLK-LINK-002", area: "LINK", meaning: "The link comes from a newer Flick Server.", fix: "Update Flick.")
    public static let linkIncomplete = Code(id: "FLK-LINK-003", area: "LINK", meaning: "The link has no key or its key is unreadable (cut when copying).", fix: "Copy the whole link again.")
    public static let linkDamaged = Code(id: "FLK-LINK-004", area: "LINK", meaning: "The link's address, path, version or TLS part is damaged.", fix: "Copy it again in full, or ask for a new one.")
    public static let linkNotSaved = Code(id: "FLK-LINK-006", area: "LINK", meaning: "The server did not answer, so the link was not saved.", fix: "Check the link, that the server is on, and try again.")

    // MARK: Casting
    public static let castDeviceGone = Code(id: "FLK-CAST-001", area: "CAST", meaning: "The cast device is no longer on the network.", fix: "Check it is on, then pick it again.")
    public static let castNothing = Code(id: "FLK-CAST-002", area: "CAST", meaning: "Nothing is being cast.", fix: "")
    public static let castChromecast = Code(id: "FLK-CAST-003", area: "CAST", meaning: "The Chromecast did not answer or closed the connection.", fix: "Check it is on the same network, restart it, and retry.")
    public static let castLoad = Code(id: "FLK-CAST-004", area: "CAST", meaning: "The Chromecast could not load the stream.", fix: "Try another version of the title, or stream from the server with transcoding allowed.")
    public static let castAirPlay = Code(id: "FLK-CAST-005", area: "CAST", meaning: "The AirPlay device refused or could not play the stream.", fix: "Check the device accepts streams from this network.")
    public static let castAddress = Code(id: "FLK-CAST-006", area: "CAST", meaning: "The device's address is not valid.", fix: "Refresh the device list.")
    public static let castRelay = Code(id: "FLK-CAST-007", area: "CAST", meaning: "Flick could not open the local relay the device pulls the video from.", fix: "Check no firewall blocks Flick on the local network.")
    public static let castProtocol = Code(id: "FLK-CAST-008", area: "CAST", meaning: "The cast device sent something malformed.", fix: "Restart the device.")
    public static let castPairWait = Code(id: "FLK-CAST-010", area: "CAST", meaning: "The AirPlay device is busy or asks to wait before another PIN attempt.", fix: "Wait a minute and retry.")
    public static let castPairFailed = Code(id: "FLK-CAST-011", area: "CAST", meaning: "The pairing with the AirPlay device failed or could not be verified.", fix: "Retry; if it persists, remove the device's pairing in its settings (Remotes and Devices) and pair again.")
    public static let castFormat = Code(id: "FLK-CAST-012", area: "CAST", meaning: "AirPlay cannot play this title: it has no video Flick can convert.", fix: "Watch it in Flick, or cast it to a Chromecast.")
    public static let castAirPlayLost = Code(id: "FLK-CAST-013", area: "CAST", meaning: "The AirPlay device could not be reached, or stopped answering.", fix: "Check it is on (wake it up) and on the same network as this computer, not a guest Wi-Fi, then retry.")
    public static let castAirPlayChannel = Code(id: "FLK-CAST-014", area: "CAST", meaning: "The encrypted connection with the AirPlay device broke or could not be checked.", fix: "Retry. If it keeps happening, remove Flick from the device's paired remotes and pair again.")
    public static let castFFmpegMissing = Code(id: "FLK-CAST-015", area: "CAST", meaning: "ffmpeg, which converts videos for AirPlay, was not found.", fix: "Reinstall Flick; when building it yourself, run `node tools/ensure-libmpv.mjs`.")
    public static let castConvertFailed = Code(id: "FLK-CAST-016", area: "CAST", meaning: "The conversion of the video for AirPlay stopped unexpectedly.", fix: "Retry; if it persists, try another version of the title (the log has ffmpeg's reason).")
    public static let castConvertSlow = Code(id: "FLK-CAST-017", area: "CAST", meaning: "The conversion of the video for AirPlay did not start in time.", fix: "Try again, or watch it in Flick. A very large or damaged file can take too long to open.")
    public static let castNoVideo = Code(id: "FLK-CAST-018", area: "CAST", meaning: "This AirPlay device does not accept the way Flick sends it a video (it answers that the request does not exist).", fix: "Cast to a Chromecast, or play the title in Flick. Some TVs only take videos from their own apps or from Apple's players.")
    public static let castOther = Code(id: "FLK-CAST-009", area: "CAST", meaning: "A casting problem with no more specific cause.", fix: "Restart the device and retry.")

    // MARK: Profiles
    public static let profWrongPin = Code(id: "FLK-PROF-001", area: "PROF", meaning: "The PIN is wrong.", fix: "Try again.")
    public static let profLocked = Code(id: "FLK-PROF-002", area: "PROF", meaning: "Too many wrong PINs: PIN entry is locked for a short time.", fix: "Wait for the delay shown.")
    public static let profPinFormat = Code(id: "FLK-PROF-003", area: "PROF", meaning: "A PIN must be exactly 4 digits.", fix: "Use 4 digits.")
    public static let profNotFound = Code(id: "FLK-PROF-004", area: "PROF", meaning: "The profile does not exist (any more).", fix: "Reopen the profile list.")
    public static let profBusy = Code(id: "FLK-PROF-005", area: "PROF", meaning: "A profile switch is already in progress.", fix: "Wait for it to finish.")
    public static let profName = Code(id: "FLK-PROF-006", area: "PROF", meaning: "A profile needs a name.", fix: "Type a name.")
    public static let profAccount = Code(id: "FLK-PROF-007", area: "PROF", meaning: "That account is not part of this profile.", fix: "")
    public static let profMergeSelf = Code(id: "FLK-PROF-008", area: "PROF", meaning: "A profile cannot be merged with itself.", fix: "")
    public static let profMergeKind = Code(id: "FLK-PROF-009", area: "PROF", meaning: "Only profiles made from server users can be merged.", fix: "")
    public static let profHideOnly = Code(id: "FLK-PROF-010", area: "PROF", meaning: "Profiles made from server users are hidden, not deleted.", fix: "Hide it instead.")
    public static let profPinHash = Code(id: "FLK-PROF-012", area: "PROF", meaning: "Flick could not protect the PIN.", fix: "Try again.")

    // MARK: Storage
    public static let stoOther = Code(id: "FLK-STO-000", area: "STO", meaning: "A file could not be read or written.", fix: "Check the disk has space and Flick may write to its folder.")
    public static let stoCredentialStore = Code(id: "FLK-STO-001", area: "STO", meaning: "The system credential store (Keychain, Credential Manager) is not available.", fix: "Unlock it or allow Flick access, then retry. Flick never keeps passwords in plain files.")
    public static let stoVaultUnreadable = Code(id: "FLK-STO-002", area: "STO", meaning: "The saved credentials cannot be read back.", fix: "Sign in to your servers again.")
    public static let stoSecretSave = Code(id: "FLK-STO-003", area: "STO", meaning: "A credential could not be saved.", fix: "Unlock the credential store and retry.")
    public static let stoFile = Code(id: "FLK-STO-004", area: "STO", meaning: "A settings or data file could not be read or written.", fix: "Check the disk space and the folder's permissions.")
    public static let stoCache = Code(id: "FLK-STO-005", area: "STO", meaning: "The metadata cache could not be written.", fix: "Clear the cache in Settings › Network & Cache.")
    public static let stoImageCache = Code(id: "FLK-STO-006", area: "STO", meaning: "The picture cache could not be written or cleared.", fix: "Check the disk space.")
    public static let stoRandom = Code(id: "FLK-STO-007", area: "STO", meaning: "The system could not provide a random key.", fix: "Restart the computer.")

    // MARK: Pictures
    public static let imgAvatarPath = Code(id: "FLK-IMG-001", area: "IMG", meaning: "An avatar address is malformed.", fix: "")
    public static let imgAvatarGone = Code(id: "FLK-IMG-002", area: "IMG", meaning: "The profile's picture is missing.", fix: "Choose a picture again.")
    public static let imgTMDBPath = Code(id: "FLK-IMG-003", area: "IMG", meaning: "A TMDB picture address is malformed.", fix: "")
    public static let imgDecode = Code(id: "FLK-IMG-004", area: "IMG", meaning: "A picture could not be decoded.", fix: "")
    public static let imgOffline = Code(id: "FLK-IMG-005", area: "IMG", meaning: "A picture of a download is not stored.", fix: "")

    // MARK: Updates
    public static let updNetwork = Code(id: "FLK-UPD-001", area: "UPD", meaning: "The update server could not be reached.", fix: "Check your connection.")
    public static let updNoRelease = Code(id: "FLK-UPD-002", area: "UPD", meaning: "No published release was found to update from.", fix: "Try later.")
    public static let updDevBuild = Code(id: "FLK-UPD-003", area: "UPD", meaning: "Updates are not installed in a development build.", fix: "")
    public static let updNoPending = Code(id: "FLK-UPD-004", area: "UPD", meaning: "There is no update waiting to be installed.", fix: "Check for updates again.")
    public static let updOther = Code(id: "FLK-UPD-005", area: "UPD", meaning: "The update failed (download, signature or installation).", fix: "Try again; download the new version manually if it persists.")

    // MARK: Window and system
    public static let sysWindow = Code(id: "FLK-SYS-001", area: "SYS", meaning: "The window could not do what was asked (fullscreen, picture-in-picture…).", fix: "Try again.")
    public static let sysTask = Code(id: "FLK-SYS-002", area: "SYS", meaning: "A background task stopped unexpectedly.", fix: "Try again; restart Flick if it persists.")

    // MARK: Screens
    public static let uiCrash = Code(id: "FLK-UI-001", area: "UI", meaning: "A screen of Flick crashed and was replaced by an error page.", fix: "Use Reload; report the code with the technical text on the page.")
    public static let uiClipboard = Code(id: "FLK-UI-002", area: "UI", meaning: "The text could not be copied to the clipboard.", fix: "Select and copy it by hand.")

    /// Every code, in the order of the table.
    public static let all: [Code] = [
        genOther, genInvalid, netOther, netUnreachable, netTimeout, netTLS,
        netServerError, netBadAnswer, netProxy, netClient, netAddress, netInsecure, authRejected,
        authForbidden, authQuickConnect, authPlaybackDenied, authPlexAccount, authNotAdmin, authAirPlayPairing,
        authAirPlayWrongPin, srvNotFound, srvUnsupported, srvNotJellyfin, srvNotConnected, srvForeignItem,
        srvPlexNoRoute, srvTMDBKey, srvNoParent, srvBadSection, srvPlexItem, srvWatchlistAccount,
        srvPlexCatalogue, playOther, playNoVersion, playRefused, playNoStream, playNoPart,
        playBlocked, playNothing, playVersionGone, plrNotFound, plrInit, plrNotRunning,
        plrCommand, plrVersion, plrMedia, plrNative, plrPiPUnavailable, dlNotConfigured, dlKind, dlNothing,
        dlDisk, dlKey, dlGone, dlRefused, dlUnstable, dlDevice,
        dlSlow, dlMediaServer, dlServer, dlNoDetails, dlPath, dlRelay,
        dlChanged, dlOpenFolder, dlBadID, dlServerGone, syncOther, syncOnlyHostMedia,
        syncControlDenied, syncRoomNotFound, syncRoomFull, syncRoomClosed, syncInvalidMedia, syncSession,
        syncSlowDown, syncChatOff, syncVersion, syncUnavailable, syncMediaUnavailable, syncNotConfigured,
        syncNoRoom, syncKind, syncDisconnected, linkNotInvitation, linkNewer, linkIncomplete,
        linkDamaged, linkNotSaved, castDeviceGone, castNothing, castChromecast, castLoad,
        castAirPlay, castAddress, castRelay, castProtocol, castPairWait, castPairFailed,
        castFormat, castAirPlayLost, castAirPlayChannel, castFFmpegMissing, castConvertFailed, castConvertSlow,
        castNoVideo, castOther, profWrongPin, profLocked, profPinFormat, profNotFound,
        profBusy, profName, profAccount, profMergeSelf, profMergeKind, profHideOnly,
        profPinHash, stoOther, stoCredentialStore, stoVaultUnreadable, stoSecretSave, stoFile,
        stoCache, stoImageCache, stoRandom, imgAvatarPath, imgAvatarGone, imgTMDBPath,
        imgDecode, imgOffline, updNetwork, updNoRelease, updDevBuild, updNoPending,
        updOther, sysWindow, sysTask, uiCrash, uiClipboard,
    ]
}

extension String {
    /// Rust's `trim_end`: drops trailing Unicode whitespace.
    func trimmingTrailingWhitespace() -> String {
        var end = endIndex
        while end > startIndex, self[index(before: end)].isWhitespace {
            end = index(before: end)
        }
        return String(self[..<end])
    }
}
