//
//  WinUISliderViewTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

final class WinUISliderViewTests: XCTestCase {
    /// On a desktop the keyboard moves a slider too: an arrow key a hundredth of the range, Page Up a tenth, while a
    /// drag lands on a ten-thousandth.
    func testTheKeyboardMovesASliderInSteps() throws {
        try onUIThread {
            let level = State(wrappedValue: 2.0)
            let host = WinUIRenderer.running { VStack { Slider(level.projectedValue).minimum(0).maximum(10) } }
            let steps = try XCTUnwrap(host.views(WinUISliderView.self).first).steps

            XCTAssertEqual(steps.key, 0.1, accuracy: 1e-9)
            XCTAssertEqual(steps.page, 1, accuracy: 1e-9)
            XCTAssertEqual(steps.drag, 0.001, accuracy: 1e-9)
        }
    }
}
