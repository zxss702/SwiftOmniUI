//
//  CoreLinkTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) @testable import SwiftOmniUIHost
import XCTest

/// What a runtime tells the core through its one line.
final class CoreLinkTests: XCTestCase {
    override func tearDown() {
        HostBoundary.setRealization(HostRealization())
        super.tearDown()
    }

    /// A runtime says its registry and the library's elements it shows none of: every other element of the library's
    /// is realized, and so is what the registry names.
    func testARuntimeRealizesTheLibrarysElementsButThoseItNames() {
        CoreLink().setRealization(
            HostRealization(
                elements: ["Text", "Test.Lamp"],
                members: [HostRealizedMember(element: "App", owner: "Test", member: "Test.BatteryChanged")]),
            unrealized: ["Map"])

        XCTAssertNil(HostRealizations.unrealized(ButtonContract.nodeType))
        XCTAssertNil(HostRealizations.unrealized(PageContract.nodeType))
        XCTAssertNil(HostRealizations.unrealized("Test.Lamp"))
        XCTAssertEqual(HostRealizations.unrealized(MapContract.nodeType), "the host realizes no `Map` (nearest: `App`).")
        XCTAssertNil(HostRealizations.unraised(owner: "Test", event: "Test.BatteryChanged"))
    }
}
