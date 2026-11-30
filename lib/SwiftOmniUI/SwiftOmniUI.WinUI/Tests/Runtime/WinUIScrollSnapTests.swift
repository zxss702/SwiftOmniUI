// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@testable import SwiftOmniUIWinUI
import XCTest

final class WinUIScrollSnapTests: XCTestCase {
    func testNativeLandingGridLeavesUnsnappedAxesAndProgrammaticMovesExact() throws {
        try onUIThread {
            let stride = State(wrappedValue: Point(x: 100, y: 0))
            let position = State(wrappedValue: ScrollPosition())
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView([.horizontal, .vertical]) {
                    Color.clear.frame(width: 950, height: 800)
                }
                .setValue(ScrollViewContract.repeatedSnapStride, stride.wrappedValue)
                .scrollIndicators(.hidden)
                .scrollPosition(position.projectedValue)
                .frame(width: 300, height: 200)
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let native = scroll.scroller.handle
            host.settle { scroll.scroller.standing.reach.x > 600 && scroll.scroller.standing.reach.y > 500 }

            position.wrappedValue.scrollTo(point: .init(x: 185, y: 173))
            host.settle { abs(scroll.scroller.standing.offset.x - 185) < 0.5 }
            XCTAssertEqual(scroll.scroller.standing.offset.x, 185, accuracy: 0.5)
            XCTAssertEqual(scroll.scroller.standing.offset.y, 173, accuracy: 0.5)

            XCTAssertTrue(swiftomniui_winui_scroller_request_snapped(native, 220, 235))
            host.settle { abs(scroll.scroller.standing.offset.x - 200) < 0.5 }
            XCTAssertEqual(scroll.scroller.standing.offset.x, 200, accuracy: 0.5)
            XCTAssertEqual(scroll.scroller.standing.offset.y, 235, accuracy: 0.5)

            stride.wrappedValue = Point(x: -100, y: 80)
            WinUITestHost.pump()
            let rtlBoundary = scroll.scroller.standing.reach.x - 200
            XCTAssertTrue(swiftomniui_winui_scroller_request_snapped(native, rtlBoundary - 25, 217))
            host.settle { abs(scroll.scroller.standing.offset.x - rtlBoundary) < 0.5 }
            XCTAssertEqual(scroll.scroller.standing.offset.x, rtlBoundary, accuracy: 0.5)
            XCTAssertEqual(scroll.scroller.standing.offset.y, 240, accuracy: 0.5)

            stride.wrappedValue = Point(x: 0, y: 0)
            WinUITestHost.pump()
            XCTAssertTrue(swiftomniui_winui_scroller_request_snapped(native, 338, 213))
            host.settle { abs(scroll.scroller.standing.offset.x - 338) < 0.5 }
            XCTAssertEqual(scroll.scroller.standing.offset.x, 338, accuracy: 0.5)
            XCTAssertEqual(scroll.scroller.standing.offset.y, 213, accuracy: 0.5)
        }
    }
}
