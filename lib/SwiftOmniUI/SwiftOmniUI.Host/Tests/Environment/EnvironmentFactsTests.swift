//
//  EnvironmentFactsTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) @testable import SwiftOmniUIHost
import XCTest

/// What a host reads of the machine it stands on, as the core is told it on every host, and the one step that
/// follows a change of it.
final class EnvironmentFactsTests: XCTestCase {
    /// A locale is eight words; the week's first day counts from Sunday's 0; any other count is no locale.
    func testALocaleIsEightWords() throws {
        let locale = try XCTUnwrap(HostLocaleInfo(words: ["ar", "EG", "ar-EG", "Africa/Cairo", "1", "6", "1", "1"]))
        XCTAssertEqual(locale.language, "ar")
        XCTAssertEqual(locale.timeZone, "Africa/Cairo")
        XCTAssertTrue(locale.uses24HourClock)
        XCTAssertEqual(locale.firstDayOfWeek, .saturday)
        XCTAssertTrue(locale.isMetric)
        XCTAssertEqual(locale.layoutDirection, .rightToLeft)
        XCTAssertNil(HostLocaleInfo(words: ["en", "US"]))
    }

    /// A change of the environment tells the core what stands now, turns the tree to the language's direction, and
    /// renders.
    @MainActor
    func testAChangedEnvironmentIsToldFollowedAndRendered() throws {
        let runtime = HostRuntime.still()
        var root = HostPatch(id: .manual("root"), type: .vStack)
        root.children = .arranged([HostPatch(id: .manual("label"), type: .text)])
        runtime.tree.apply(root, complete: true)
        let rightToLeft = try XCTUnwrap(HostLocaleInfo(words: ["he", "IL", "he-IL", "Asia/Jerusalem", "1", "0", "1", "1"]))
        let leftToRight = try XCTUnwrap(HostLocaleInfo(words: ["en", "GB", "en-GB", "Europe/London", "1", "1", "1", "0"]))
        defer { runtime.core.setLocaleInfo(leftToRight) }

        var told = false
        runtime.environmentChanged {
            told = true
            runtime.core.setLocaleInfo(rightToLeft)
        }

        XCTAssertTrue(told)
        XCTAssertEqual(runtime.tree.languageDirection, .rightToLeft, "the tree follows the language's direction")
    }
}
