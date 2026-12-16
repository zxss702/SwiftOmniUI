//
//  Draw+Geometry.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/13.
//

extension Draw {
    static func drawGeometry(_ path: Path) -> DrawCommand {
        DrawCommand(.drawGeometry, [.numbers(path.geometry.numbers)])
    }
    static func fillGeometry(_ path: Path) -> DrawCommand {
        DrawCommand(.fillGeometry, [.numbers(path.geometry.numbers)])
    }
    static func completeStrokeStyle(_ style: StrokeStyle) -> DrawCommand {
        DrawCommand(.completeStrokeStyle, [
            .number(style.lineWidth), .enumeration(style.lineCap.rawValue), .enumeration(style.lineJoin.rawValue),
            .number(style.miterLimit), .numbers(style.dash), .number(style.dashPhase),
        ])
    }
}
