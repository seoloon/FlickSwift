import Testing
@testable import FlickUI

@Suite("SheetDrag")
struct SheetDragTests {
    @Test func aLongDragDismisses() {
        #expect(SheetDrag.dismisses(translation: 130, velocity: 0, dismissible: true))
    }

    @Test func aFlickDismisses() {
        #expect(SheetDrag.dismisses(translation: 30, velocity: 700, dismissible: true))
    }

    @Test func aShortSlowDragStays() {
        #expect(!SheetDrag.dismisses(translation: 60, velocity: 100, dismissible: true))
    }

    @Test func aLockedSheetNeverDismisses() {
        #expect(!SheetDrag.dismisses(translation: 400, velocity: 2000, dismissible: false))
    }

    @Test func compactWidthIsASheet() {
        #expect(DialogPlacement(compactWidth: true) == .bottomSheet)
        #expect(DialogPlacement(compactWidth: false) == .centered)
    }
}
