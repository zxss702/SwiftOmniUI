//
//  ShapeArithmetic+Commands.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

/// A shape's lines and its stroke, as every host draws them.
/// Design: docs/design/host/layout.md#a-shapes-own-geometry
extension ShapeArithmetic {
    /// Points joined by lines - a move, then lines - closed where the shape is; a point that is no number is left
    /// out.
    public static func curves(through points: [Point], closed: Bool) -> [HostCurveCommand] {
        let finite = points.filter { $0.x.isFinite && $0.y.isFinite }
        guard let first = finite.first else { return [] }
        return [.move(first)] + finite.dropFirst().map { .line($0) } + (closed ? [.close] : [])
    }

    /// A stroke's width, never below nothing, nothing where it is no number.
    public static func strokeWidth(_ width: Double) -> Double {
        width.isFinite ? max(0, width) : 0
    }

    /// Dashes and gaps as lengths: SwiftOmniUI measures them in stroke widths.
    public static func dashLengths(_ dashes: [Double], strokeWidth: Double) -> [Double] {
        dashes.map { max(0, $0) * strokeWidth }
    }
}
