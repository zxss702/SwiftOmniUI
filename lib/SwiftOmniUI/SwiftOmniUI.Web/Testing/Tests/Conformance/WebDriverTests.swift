//
//  WebDriverTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/7.
//

@_spi(Host) import SwiftOmniUIConformance
import XCTest

/// What the Web driver does past the browser it says so: an act done on any element - a window's phase told, a
/// file dialog answered, a drag dispatched - is the host's own, wherever it is done.
@MainActor
final class WebDriverTests: XCTestCase {
    func testAnActTheDriverDoesItselfIsTheHostsOwnOnAnyElement() {
        let driver = WebDriver()
        for ability in [
            "switchAway on Window", "minimize on Window", "close on Window", "answerFiles on Window",
            "dragAndDrop on ColorPicker", "dragAndDrop on Text",
        ] {
            XCTAssertNotNil(driver.byHost(ability), ability)
        }
        XCTAssertNil(driver.byHost("tap on Button"), "the browser's own input is no host's")
    }
}
