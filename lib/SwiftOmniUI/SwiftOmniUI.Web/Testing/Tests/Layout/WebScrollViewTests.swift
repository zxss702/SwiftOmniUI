//
//  WebScrollViewTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/7.
//

@_spi(Host) import SwiftOmniUICore
@testable import SwiftOmniUIWeb
import XCTest

/// A scroller keeps the user's scrolling to itself only along the ways it scrolls: across it, the scrolling goes
/// on to the scroller around it.
@MainActor
final class WebScrollViewTests: XCTestCase {
    func testAScrollerKeepsOnlyTheWaysItScrolls() {
        let scroller = WebScrollView()
        defer { scroller.detach() }

        scroller.apply(orientation: .horizontal, bars: .automatic, offset: nil)
        XCTAssertEqual(WebPage.style(of: scroller.node, "overscroll-behavior-x"), "contain")
        XCTAssertEqual(WebPage.style(of: scroller.node, "overscroll-behavior-y"), "auto", "down, the page scrolls on")

        scroller.apply(orientation: .vertical, bars: .automatic, offset: nil)
        XCTAssertEqual(WebPage.style(of: scroller.node, "overscroll-behavior-x"), "auto")
        XCTAssertEqual(WebPage.style(of: scroller.node, "overscroll-behavior-y"), "contain")
    }
}
