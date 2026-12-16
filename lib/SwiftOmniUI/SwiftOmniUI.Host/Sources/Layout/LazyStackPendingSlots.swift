//
//  LazyStackPendingSlots.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/11/27.
//

@_spi(Host) import SwiftOmniUICore

/// Occupancy of the still-visible arrangement while a lazy stack measures its
/// replacement. An incoming estimate cannot spend a retained row's spacing.
@_spi(Host) public struct LazyStackPendingSlots {
    private let axis: StackArithmetic.Axis
    private let direction: LayoutDirection
    private let gap: Double
    private var occupied: [(start: Double, end: Double)] = []

    public init(axis: StackArithmetic.Axis, direction: LayoutDirection, spacing: Double?) {
        self.axis = axis
        self.direction = direction
        gap = spacing ?? StackArithmetic.automaticSpacing
    }

    public mutating func retain(_ frame: Rect, margin: EdgeInsets) {
        if frame.width > 0, frame.height > 0 { occupied.append(footprint(frame, margin)) }
    }

    public mutating func reserve(_ frame: Rect, margin: EdgeInsets) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return true }
        let next = footprint(frame, margin)
        // Allow subpixel rounding at native allocation boundaries.
        if occupied.contains(where: {
            next.start < $0.end + gap - 0.5 && next.end + gap - 0.5 > $0.start
        }) { return false }
        occupied.append(next)
        return true
    }

    private func footprint(_ frame: Rect, _ margin: EdgeInsets) -> (start: Double, end: Double) {
        if axis == .vertical {
            return (frame.y - margin.top, frame.y + frame.height + margin.bottom)
        }
        let reversed = direction == .rightToLeft
        return (frame.x - (reversed ? margin.right : margin.left),
                frame.x + frame.width + (reversed ? margin.left : margin.right))
    }
}
