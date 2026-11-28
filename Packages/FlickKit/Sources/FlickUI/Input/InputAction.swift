/// What a key, a remote button or a game controller asks for: the actions of
/// `DESK/ui/src/nav/input.ts`, whatever device sent them (`InputRouter`).
enum InputAction: Hashable, Sendable {
    case move(Direction)
    case activate
    case back
    case playPause
    case seek(seconds: Double)
    case tab(delta: Int)
    /// The View button (the desktop's Menu key): toggles Flick Frame.
    case menu

    enum Direction: Hashable, Sendable { case up, down, left, right }
}
