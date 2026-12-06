// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

final class WinUINavigationTransitionTests: XCTestCase {
    func testPushAndPopKeepTheOutgoingTreeUntilOppositeSlidesFinish() throws {
        try onUIThread {
            guard swiftomniui_winui_animations_enabled() else { throw XCTSkip("System animations are off") }
            let path = State(wrappedValue: [Int]())
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                NavigationStack(path: path.projectedValue) {
                    Text("Root content").frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.red).id("navigation-root")
                        .navigationDestination(for: Int.self) { _ in
                            Text("Destination content").frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.blue).id("navigation-destination")
                        }
                }
            }
            let navigation = try XCTUnwrap(host.views(WinUINavigationView.self).first)
            let root = try XCTUnwrap(navigation.presentedPage)
            let landing = root.origin.x
            path.wrappedValue = [1]
            host.runtime.pump.turn()
            let destination = try XCTUnwrap(navigation.presentedPage)
            XCTAssertFalse(destination === root)
            XCTAssertEqual(navigation.lastNavigationDirection, 1, "Push uses SlideNavigationTransitionEffect.FromRight")
            XCTAssertFalse(root.isDetached)
            host.settle { destination.isAttached && !root.isAttached }
            XCTAssertTrue(destination.isAttached)
            XCTAssertEqual(destination.origin.x, landing, accuracy: 1)

            path.wrappedValue = []
            host.runtime.pump.turn()
            XCTAssertTrue(navigation.presentedPage === root)
            XCTAssertEqual(navigation.lastNavigationDirection, -1, "Pop uses SlideNavigationTransitionEffect.FromLeft")
            XCTAssertFalse(destination.isDetached, "The outgoing page keeps its drawing resources during the slide")
            XCTAssertTrue(destination.sourceElement?.isDeparting == true)
            host.settle { destination.isDetached }
            XCTAssertTrue(destination.isDetached)
            XCTAssertTrue(root.isAttached)
            XCTAssertEqual(root.origin.x, landing, accuracy: 1)
        }
    }

    func testInterruptedPopDoesNotReleaseARevivedPage() throws {
        try onUIThread {
            let path = State(wrappedValue: [Int]())
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                NavigationStack(path: path.projectedValue) {
                    Text("Root").navigationDestination(for: Int.self) { Text("Page \($0)") }
                }
            }
            let navigation = try XCTUnwrap(host.views(WinUINavigationView.self).first)
            path.wrappedValue = [1]
            host.runtime.pump.turn()
            let page = try XCTUnwrap(navigation.presentedPage)
            path.wrappedValue = []
            host.runtime.pump.turn()
            path.wrappedValue = [1]
            host.runtime.pump.turn()
            XCTAssertTrue(navigation.presentedPage === page)
            for _ in 0..<40 { host.step() }
            XCTAssertTrue(page.isAttached)
            XCTAssertFalse(page.isDetached)
            XCTAssertFalse(page.sourceElement?.isDeparting == true)
            path.wrappedValue = []
            host.runtime.pump.turn()
            host.settle { page.isDetached }
            XCTAssertTrue(page.isDetached)
        }
    }

    func testReducedMotionFinishesDepartureOutsideReconciliation() throws {
        try onUIThread {
            let path = State(wrappedValue: [Int]())
            let host = WinUIRenderer.running(reducesMotion: true) {
                NavigationStack(path: path.projectedValue) {
                    Text("Root").navigationDestination(for: Int.self) { Text("Page \($0)") }
                }
            }
            let navigation = try XCTUnwrap(host.views(WinUINavigationView.self).first)
            let root = try XCTUnwrap(navigation.presentedPage)
            path.wrappedValue = [1]
            host.runtime.pump.turn()
            let page = try XCTUnwrap(navigation.presentedPage)
            path.wrappedValue = []
            host.runtime.pump.turn()
            XCTAssertTrue(navigation.presentedPage === root)
            host.settle { page.isDetached }
            XCTAssertTrue(page.isDetached)
            XCTAssertTrue(root.isAttached)
        }
    }

}
