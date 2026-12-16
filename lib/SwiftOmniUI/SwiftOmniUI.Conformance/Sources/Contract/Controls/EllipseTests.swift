//
//  EllipseTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `EllipseContract` on a host: an ellipse fills its room inside its curve, and nothing beyond it.
@_spi(Host) public enum EllipseTests: ConformanceFamily {
    public static let name = "Ellipse"

    public static var cases: [ConformanceCase] {
        [
            Aspects.standsAlone("Ellipse"),
            ConformanceCase("anEllipseFillsItsRoomInsideItsCurve", proves: [
                Covered(ShapeContract.fill, on: "Ellipse"),
            ]) { s in
                s.start { VStack { Ellipse().fill(.red).frame(width: 100).frame(height: 60).id("shape") }.horizontalAlignment(.start) }
                let shape = try s.element("shape")

                try s.settle { try s.shows(.red, on: shape, at: Point(50, 30)) }
                s.expect(try s.color(of: shape, at: Point(50, 30)), .red, "its middle")
                s.expect(try s.color(of: shape, at: Point(5, 30)), .red, "its left, inside the curve")
                s.expect(try s.color(of: shape, at: Point(3, 3)), nil, "its corner, beyond the curve")
            },
        ]
    }
}
