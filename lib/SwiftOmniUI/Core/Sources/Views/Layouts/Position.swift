//
//  Position.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/11/27.
//

extension View {
    /// Places this view's center at a point in its parent's coordinate space.
    public func position(x: Double = 0, y: Double = 0) -> some View {
        position(Point(x, y))
    }

    /// Places this view's center at `point` in its parent's coordinate space.
    public func position(_ point: Point) -> some View {
        PositionLayout(point: point) { self }
            .horizontalAlignment(.fill)
            .verticalAlignment(.fill)
    }
}

/// Placement takes the offered room, but the child chooses its own size for
/// that proposal. Moving the center does not affect either size.
private struct PositionLayout: Layout {
    typealias Cache = Void
    let point: Point

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> Size {
        guard let child = subviews.first else { return .zero }
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil }
        let height = proposal.height.flatMap { $0.isFinite ? max(0, $0) : nil }
        if let width, let height { return Size(width: width, height: height) }
        let size = child.sizeThatFits(ProposedViewSize(width: width, height: height))
        return Size(width: width ?? size.width, height: height ?? size.height)
    }

    func placeSubviews(in bounds: Rect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        subviews.first?.place(
            at: Point(bounds.x + point.x, bounds.y + point.y),
            anchor: .center, proposal: proposal)
    }
}
