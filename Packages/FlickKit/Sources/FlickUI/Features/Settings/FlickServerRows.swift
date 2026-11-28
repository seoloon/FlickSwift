import SwiftUI

/// The tabs of Settings › Flick Server (`FlickServerSettings.tsx`). tvOS keeps
/// no downloads (D-C5-2), so no Downloads tab there.
enum FlickServerTab: String, CaseIterable, Hashable, Sendable {
    case connection, watch, downloads

    var title: String {
        switch self {
        case .connection: L("Connection")
        case .watch: L("Watch Together")
        case .downloads: L("Downloads")
        }
    }

    static var available: [FlickServerTab] {
        #if os(tvOS)
        [.connection, .watch]
        #else
        allCases
        #endif
    }

    /// `tabOf`: an unknown tab, or one this platform lacks, is Connection.
    init(param: String?) {
        self = param.flatMap(Self.init(rawValue:)).flatMap { Self.available.contains($0) ? $0 : nil } ?? .connection
    }
}

/// One server, one invitation link, three things: the connection to it,
/// watch together and downloads (`FlickServerSettings`).
struct FlickServerRows: View {
    /// The tab the route asked for (`Route.settings(tab:)`).
    var param: String?
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var tab: FlickServerTab

    init(tab param: String?) {
        self.param = param
        _tab = State(initialValue: FlickServerTab(param: param))
    }

    var body: some View {
        Group {
            Segmented(FlickServerTab.available.map { Choice($0, $0.title) }, selection: $tab, label: L("Flick Server"))
                .tvFocusSection()
            if app.server.info == nil, tab != .connection {
                Notice(tone: .warn) { Text(L("No Flick Server is set up yet: add its invitation link in the Connection tab.")) }
            }
            switch tab {
            case .connection: ConnectionRows()
            case .watch: WatchSettingsRows()
            case .downloads:
                #if os(tvOS)
                EmptyView()
                #else
                DownloadsRows()
                #endif
            }
        }
        .onChange(of: param) { _, new in tab = FlickServerTab(param: new) }
        // A `flickserver://` link was opened: its field is on Connection.
        .onChange(of: router.invitationDraft, initial: true) { _, draft in if draft != nil { tab = .connection } }
    }
}
