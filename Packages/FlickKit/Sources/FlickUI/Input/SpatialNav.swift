import CoreGraphics

/// Where a move goes, from frames alone: Norigin's `smartNavigate` with
/// `distanceCalculationMethod: "center"` (`DESK/ui/src/nav/spatial.ts`),
/// over one flat list instead of Norigin's tree. Window coordinates, y down.
enum SpatialNav {
    /// `ADJACENT_SLICE_THRESHOLD`: a candidate overlapping 20 % of the
    /// current frame across the move is in its slice.
    static let adjacentSliceThreshold: CGFloat = 0.2
    /// `ADJACENT_SLICE_WEIGHT` / `DIAGONAL_SLICE_WEIGHT`: in the slice is 5× better.
    static let adjacentSliceWeight: CGFloat = 5
    static let diagonalSliceWeight: CGFloat = 1
    /// `MAIN_COORDINATE_WEIGHT`: the main distance counts 5× the secondary.
    static let mainCoordinateWeight: CGFloat = 5

    /// The best candidate `toward` from `from`, if any lies that way.
    /// Ties go to the earlier candidate (lodash `sortBy` is stable).
    static func next(from: CGRect, toward: InputAction.Direction, among: [(id: AnyHashable, frame: CGRect)]) -> AnyHashable? {
        let vertical = toward == .up || toward == .down
        let incremental = toward == .down || toward == .right
        // `getCutoffCoordinate`: the current frame's far edge, a candidate's near one.
        let cutoff = vertical ? (incremental ? from.maxY : from.minY) : (incremental ? from.maxX : from.minX)
        let ref = Edge(toward, sibling: false, from)
        var best: (id: AnyHashable, priority: CGFloat)?
        for candidate in among {
            let frame = candidate.frame
            let start = vertical ? (incremental ? frame.minY : frame.maxY) : (incremental ? frame.minX : frame.maxX)
            guard incremental ? start >= cutoff : start <= cutoff else { continue }
            let score = priority(ref, Edge(toward, sibling: true, frame))
            if best.map({ score < $0.priority }) ?? true { best = (candidate.id, score) }
        }
        return best?.id
    }

    /// Where focus lands without one (`getChildClosestToOrigin`, left to right).
    static func first(among: [(id: AnyHashable, frame: CGRect)]) -> AnyHashable? {
        var best: (id: AnyHashable, distance: CGFloat)?
        for candidate in among {
            let distance = abs(candidate.frame.minX) + abs(candidate.frame.minY)
            if best.map({ distance < $0.distance }) ?? true { best = (candidate.id, distance) }
        }
        return best?.id
    }

    /// `getRefCorners`: the edge facing the move (the current frame's leading
    /// one, a candidate's trailing one) as its main coordinate and its span
    /// on the other axis (corners `a` and `b`).
    private struct Edge {
        var main: CGFloat
        var low: CGFloat
        var high: CGFloat

        init(_ direction: InputAction.Direction, sibling: Bool, _ frame: CGRect) {
            switch direction {
            case .up: main = sibling ? frame.maxY : frame.minY
            case .down: main = sibling ? frame.minY : frame.maxY
            case .left: main = sibling ? frame.maxX : frame.minX
            case .right: main = sibling ? frame.minX : frame.maxX
            }
            let vertical = direction == .up || direction == .down
            low = vertical ? frame.minX : frame.minY
            high = vertical ? frame.maxX : frame.maxY
        }
    }

    /// `sortSiblingsByPriority`: lower is better.
    private static func priority(_ ref: Edge, _ sibling: Edge) -> CGFloat {
        // `isAdjacentSlice`.
        let threshold = (ref.high - ref.low) * adjacentSliceThreshold
        let intersection = max(0, min(ref.high, sibling.high) - max(ref.low, sibling.low))
        let adjacent = intersection >= threshold
        // `getPrimaryAxisDistance`, and `getSecondaryAxisDistance` with `center`.
        let mainDistance = abs(sibling.main - ref.main)
        let centerDistance = abs((ref.low + ref.high) / 2 - (sibling.low + sibling.high) / 2)
        // Outside the slice the two swap: the sideways distance weighs most.
        let (primary, secondary) = adjacent ? (mainDistance, centerDistance) : (centerDistance, mainDistance)
        let total = primary * mainCoordinateWeight + secondary
        // + 1: a zero distance still takes the slice's weight.
        return (total + 1) / (adjacent ? adjacentSliceWeight : diagonalSliceWeight)
    }
}
