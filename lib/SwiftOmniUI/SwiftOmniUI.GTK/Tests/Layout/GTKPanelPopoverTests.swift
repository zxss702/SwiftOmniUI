// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIGTK
@testable import SwiftOmniUIGTK
import XCTest

@MainActor
final class GTKPanelPopoverTests: XCTestCase {
    func testMenuAndCardFollowTheirNativeParent() {
        onUIThread {
            _ = GTKTestHost.app
            let first = GTKPanelView()
            let second = GTKPanelView()
            let menu = GTKContextMenu(GTKMenu([]), on: first.widget)
            first.contextMenu = menu
            let card = GTKPopoverView()
            card.anchor = { first }
            card.setOpen(true)

            XCTAssertEqual(first.popovers, [menu.popover, card.popover])
            XCTAssertEqual(gtk_widget_get_parent(card.popover), first.widget)

            card.setOpen(false)
            card.anchor = { second }
            card.setOpen(true)
            XCTAssertEqual(first.popovers, [menu.popover])
            XCTAssertEqual(second.popovers, [card.popover])
            XCTAssertEqual(gtk_widget_get_parent(card.popover), second.widget)

            first.contextMenu = nil
            XCTAssertTrue(first.popovers.isEmpty)
            card.detach()
            XCTAssertTrue(second.popovers.isEmpty)
            XCTAssertNil(gtk_widget_get_parent(card.popover))
        }
    }
}
