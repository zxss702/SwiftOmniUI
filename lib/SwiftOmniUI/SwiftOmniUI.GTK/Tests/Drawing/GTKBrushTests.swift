//
//  GTKBrushTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/28.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIGTK
import XCTest

private let red: UInt32 = 0xFFFF_0000
private let blue: UInt32 = 0xFF00_00FF

/// Red out to 0.6 of the reach from the middle, blue past it: the edge between says how far the gradient reaches.
private let circle = Brush.radialGradient([
    GradientStop(Color("#FF0000"), 0), GradientStop(Color("#FF0000"), 0.6),
    GradientStop(Color("#0000FF"), 0.6), GradientStop(Color("#0000FF"), 1),
])

final class GTKBrushTests: XCTestCase {
    /// A radial gradient is a circle whatever it paints: on a box 200 by 100 it reaches 100 down as across, so 40
    /// above the middle is red - an ellipse would reach 50 down and paint it blue; turned 100 by 200, 40 left of the
    /// middle is red.
    func testARadialGradientIsACircleOnABoxNotSquare() {
        onUIThread {
            let host = GTKRenderer.running {
                VStack {
                    ZStack {}.background(circle).frame(width: 200).frame(height: 100)
                    Rectangle().fill(circle).frame(width: 200).frame(height: 100)
                    ZStack {}.background(circle).frame(width: 100).frame(height: 200)
                    Rectangle().fill(circle).frame(width: 100).frame(height: 200)
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let boxes = host.views(GTKZStackView.self)
            let shapes = host.views(GTKShapeView.self)
            XCTAssertEqual([boxes.count, shapes.count], [2, 2])
            host.settle { (boxes + shapes).allSatisfy { $0.pixels(at: [(50, 50)]) != [0] } }

            for view in [boxes[0], shapes[0]] {
                XCTAssertEqual(view.pixels(at: [(100, 10), (30, 50)]), [red, blue], "wide \(type(of: view))")
            }
            for view in [boxes[1], shapes[1]] {
                XCTAssertEqual(view.pixels(at: [(10, 100), (50, 170)]), [red, blue], "tall \(type(of: view))")
            }
        }
    }
}
