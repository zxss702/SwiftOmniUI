//
//  AndroidColorBoxViewTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/24.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIAndroid
import XCTest

final class AndroidColorBoxViewTests: XCTestCase {
    static var allTests: [(String, (AndroidColorBoxViewTests) -> () throws -> Void)] {
        [
            ("testABoxDrawsItsColourWithinItsCornersOverItsBackground", testABoxDrawsItsColourWithinItsCornersOverItsBackground),
            ("testABoxAsksForNoRoom", testABoxAsksForNoRoom),
            ("testACornerRoundsNoMoreThanHalfTheSideItRounds", testACornerRoundsNoMoreThanHalfTheSideItRounds),
        ]
    }

    /// One rounded corner, the bottom left, shows the background there and nowhere else.
    func testABoxDrawsItsColourWithinItsCornersOverItsBackground() throws {
        try onMainActor {
            let host = AndroidRenderer.running {
                ColorPicker(Color("#FF0000"))
                    .cornerRadius(topLeft: 0, topRight: 0, bottomLeft: 20, bottomRight: 0)
                    .background(Color("#00FF00"))
                    .frame(width: 100)
                    .frame(height: 100)
                    .horizontalAlignment(.start)
                    .verticalAlignment(.start)
            }
            host.layOut()

            let box = try XCTUnwrap(host.views(AndroidColorBoxView.self).first)
            let drawn = box.pixels(at: [(1, 198), (198, 198), (1, 1), (100, 100)])
            XCTAssertEqual(
                drawn, [0xFF00_FF00, 0xFFFF_0000, 0xFFFF_0000, 0xFFFF_0000], drawn.map { String($0, radix: 16) }.description)
        }
    }

    /// A corner rounds no more than half the side it rounds, by the host layer's rule: a radius wider than a short
    /// box rounds it in a quarter of an ellipse, long across and half the box tall.
    func testACornerRoundsNoMoreThanHalfTheSideItRounds() throws {
        try onMainActor {
            let host = AndroidRenderer.running {
                ColorPicker(Color("#FF0000"))
                    .cornerRadius(100)
                    .background(Color("#00FF00"))
                    .frame(width: 200)
                    .frame(height: 40)
                    .horizontalAlignment(.start)
                    .verticalAlignment(.start)
            }
            host.layOut()

            let box = try XCTUnwrap(host.views(AndroidColorBoxView.self).first)
            let drawn = box.pixels(at: [(60, 8), (200, 8)])
            XCTAssertEqual(drawn, [0xFF00_FF00, 0xFFFF_0000], drawn.map { String($0, radix: 16) }.description)
        }
    }

    /// A box shows nothing of its own: without a size, a start-aligned box in a stack is as narrow as can be.
    func testABoxAsksForNoRoom() throws {
        try onMainActor {
            let host = AndroidRenderer.running {
                VStack {
                    ColorPicker(Color("#FF0000")).frame(height: 10).horizontalAlignment(.start)
                }
            }
            host.layOut()

            let box = try XCTUnwrap(host.views(AndroidColorBoxView.self).first)
            XCTAssertTrue(box.frame == (0, 0, 0, 20), "\(box.frame)")
        }
    }
}
