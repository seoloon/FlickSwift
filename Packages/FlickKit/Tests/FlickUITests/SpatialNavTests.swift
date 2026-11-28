import Testing
import CoreGraphics
@testable import FlickUI

/// Norigin's `center` distance (`DESK/ui/src/nav/spatial.ts`), on frames alone.
@Suite struct SpatialNavTests {
    private func card(_ id: String, x: CGFloat, y: CGFloat = 0, width: CGFloat = 100, height: CGFloat = 150) -> (id: AnyHashable, frame: CGRect) {
        (AnyHashable(id), CGRect(x: x, y: y, width: width, height: height))
    }

    @Test func movesToTheNearestCardOnTheRight() {
        let from = CGRect(x: 0, y: 0, width: 100, height: 150)
        let shelf = [card("far", x: 240), card("near", x: 120), card("left", x: -120)]
        #expect(SpatialNav.next(from: from, toward: .right, among: shelf) == AnyHashable("near"))
        #expect(SpatialNav.next(from: from, toward: .left, among: shelf) == AnyHashable("left"))
    }

    /// Only what lies wholly past the current frame's edge counts (`getCutoffCoordinate`).
    @Test func ignoresCandidatesBehind() {
        let from = CGRect(x: 200, y: 0, width: 100, height: 150)
        let behind = [card("left", x: 0), card("overlapping", x: 250), card("above", x: 200, y: -200)]
        #expect(SpatialNav.next(from: from, toward: .right, among: behind) == nil)
        #expect(SpatialNav.next(from: from, toward: .down, among: behind) == nil)
        #expect(SpatialNav.next(from: from, toward: .up, among: behind) == AnyHashable("above"))
        #expect(SpatialNav.next(from: from, toward: .right, among: []) == nil)
    }

    /// Down from (0, 0, 100, 100). The card in the column (0, 300) overlaps
    /// the slice: (200 × 5 + 0 + 1) / 5 = 200.2. The diagonal one
    /// (150, 120), nearer (its centre 192 pt away against 300), is outside
    /// it, so its sideways 150 pt weighs 5×: (150 × 5 + 20 + 1) / 1 = 771.
    @Test func prefersTheAlignedRowOverACloserDiagonal() {
        let from = CGRect(x: 0, y: 0, width: 100, height: 100)
        let below = [card("diagonal", x: 150, y: 120, height: 100), card("aligned", x: 0, y: 300, height: 100)]
        #expect(SpatialNav.next(from: from, toward: .down, among: below) == AnyHashable("aligned"))
        #expect(SpatialNav.adjacentSliceWeight == 5 && SpatialNav.mainCoordinateWeight == 5)
        #expect(SpatialNav.adjacentSliceThreshold == 0.2 && SpatialNav.diagonalSliceWeight == 1)
    }

    /// No focus yet: the target closest to the window's top left (`getChildClosestToOrigin`).
    @Test func firstIsClosestToTheOrigin() {
        let targets = [card("b", x: 300, y: 40), card("a", x: 40, y: 100), card("c", x: 0, y: 400)]
        #expect(SpatialNav.first(among: targets) == AnyHashable("a"))
        #expect(SpatialNav.first(among: []) == nil)
    }
}
