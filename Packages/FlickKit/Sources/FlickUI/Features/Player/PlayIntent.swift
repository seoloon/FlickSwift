import FlickCore

// MARK: - Route (`DESK/ui/src/features/player/route.ts`)

/// A playback to open: the desktop's `/play` route (`playPath`, `PlayerRoute`).
/// The player is an overlay of the router (D9), not a page of the stack.
struct PlayIntent: Hashable, Sendable {
    var item: ItemRef
    var startMs: Int
    /// Ask the server for prerolls before starting (a fresh start of a
    /// title): the desktop's `pre` parameter, which every switch from the
    /// player itself sets to `"0"`.
    var lookForPrerolls: Bool
    /// This playback is a preroll: the title (and the clips after this one) it leads to.
    var preroll: PrerollChain?

    init(item: ItemRef, startMs: Int = 0, lookForPrerolls: Bool = true, preroll: PrerollChain? = nil) {
        self.item = item
        self.startMs = max(0, startMs)
        self.lookForPrerolls = lookForPrerolls
        self.preroll = preroll
    }
}

/// The clips still to come before a title (`main` / `rest` of the route).
struct PrerollChain: Hashable, Sendable {
    var main: ItemRef
    var rest: [ItemRef]
}
