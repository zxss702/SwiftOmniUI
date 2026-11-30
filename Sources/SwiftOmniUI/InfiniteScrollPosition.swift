// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

/// Position in a tiled scroll surface. The signed index never becomes a
/// floating-point pixel offset; only the distance inside one tile does.
public struct InfiniteScrollCoordinate: Equatable, Sendable {
    public var index: Int64
    public var offset: Double

    public init(index: Int64 = 0, offset: Double = 0) {
        self.index = index
        self.offset = offset
    }

    /// Applies a logical delta in constant time, including negative movement
    /// and deltas which cross many tiles at once.
    func advanced(by delta: Double, extent: Double) -> Self {
        let distance = offset + delta
        guard distance.isFinite else { return self }
        var local = distance.truncatingRemainder(dividingBy: extent)
        var tiles = ((distance - local) / extent).rounded()
        if local < 0 { tiles -= 1; local += extent }
        if local >= extent { tiles += 1; local = 0 }
        guard let increment = Int64(exactly: tiles) else {
            return Self(index: tiles < 0 ? Int64.min : Int64.max - 1)
        }
        let (destination, overflow) = index.addingReportingOverflow(increment)
        return overflow || destination == Int64.max ? Self(index: increment < 0 ? Int64.min : Int64.max - 1)
            : Self(index: destination, offset: local)
    }

    /// Clamps to the range of viewport origins, not the last content tile.
    func clamped(to bounds: Range<Int64>?, extent: Double, viewport: Double) -> Self {
        guard let bounds else { return self }
        let start = Self(index: bounds.lowerBound)
        guard !bounds.isEmpty else { return start }
        let end = Self(index: bounds.upperBound).advanced(by: -max(0, viewport), extent: extent)
        if index < start.index || end.index < start.index { return start }
        if index > end.index || (index == end.index && offset > end.offset) { return end }
        return self
    }

}

/// External navigation request or the resting location of an infinite surface.
public struct InfiniteScrollPosition: Equatable, Sendable {
    public var x: InfiniteScrollCoordinate
    public var y: InfiniteScrollCoordinate

    public init(x: InfiniteScrollCoordinate = .init(), y: InfiniteScrollCoordinate = .init()) {
        self.x = x
        self.y = y
    }

    var tile: Self { Self(x: .init(index: x.index), y: .init(index: y.index)) }
}

/// The small, bounded run of equal-size tiles a surface requests. Ranges
/// include an offscreen guard tile on either side (and a partial last tile).
/// `width` and `height` exclude pinned chrome.
public struct InfiniteScrollViewport: Equatable, Sendable {
    public let columns: Range<Int64>
    public let rows: Range<Int64>
    public let firstVisibleColumn: Int64
    /// Last visible column, inclusive. Does not count the offscreen guard tile.
    /// On a snapping axis, up to half a point at the trailing edge is rounded away.
    public let lastVisibleColumn: Int64
    public let firstVisibleRow: Int64
    public let width: Double
    public let height: Double
}
