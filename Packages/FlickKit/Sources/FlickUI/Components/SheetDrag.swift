import CoreGraphics

/// Where a dialog sits. Only iOS reads it: compact width (iPhone) anchors it
/// to the bottom as a sheet, the iPad and the other platforms centre it.
enum DialogPlacement: Equatable {
    case centered, bottomSheet

    init(compactWidth: Bool) { self = compactWidth ? .bottomSheet : .centered }
}

/// When a downward drag on a sheet lets go of it.
enum SheetDrag {
    static let distance: CGFloat = 120
    /// Points per second.
    static let velocity: CGFloat = 600

    static func dismisses(translation: CGFloat, velocity: CGFloat, dismissible: Bool) -> Bool {
        dismissible && (translation > distance || velocity > Self.velocity)
    }
}
