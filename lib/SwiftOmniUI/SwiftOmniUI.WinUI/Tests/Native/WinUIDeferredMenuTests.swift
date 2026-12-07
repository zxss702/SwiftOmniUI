// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIWinUI
@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

final class WinUIDeferredMenuTests: XCTestCase {
    func testToolbarMenuGivesASymbolLabelItsOwnRoom() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                NavigationStack {
                    ScrollView { Text("Models") }
                        .navigationTitle("Settings")
                        .toolbar {
                            ToolbarItem(placement: .primaryAction) {
                                Menu { Button("Add model") {} } label: { Image(systemName: "\u{E710}") }
                            }
                        }
                }
            }
            let menu = try XCTUnwrap(host.views(WinUIMenuButtonView.self).first)
            let symbol = try XCTUnwrap(host.views(WinUIImageView.self).first)
            host.settle { symbol.isAttached && symbol.laidOutFrame.width > 0 }
            XCTAssertTrue(menu.isToolbarControl)
            XCTAssertTrue(symbol.isAttached)
            XCTAssertGreaterThan(symbol.laidOutFrame.width, 0)
            XCTAssertGreaterThan(symbol.laidOutFrame.height, 0)

            swiftomniui_winui_menu_open_for_testing(menu.handle)
            host.settle { menu.shown.titles.contains("Add model") }
            XCTAssertTrue(menu.shown.titles.contains("Add model"))
        }
    }

    func testNativeOpeningRequestsOneLevelAndPreservesTheFlyout() throws {
        try onUIThread {
            let previous = HostRealizations.current
            CoreLink().setRealization(WinUIRegistrations.registry.realization, unrealized: WinUIRealization.unmade)
            defer { HostRealizations.current = previous }
            let trace = WinUIMenuTrace()
            let entries = State(wrappedValue: ["Leaf"])
            let host = WinUIRenderer.running {
                VStack {
                    Menu {
                        trace.root += 1
                        return Menu {
                            trace.child += 1
                            return ForEach(entries.wrappedValue, id: \.self) { name in
                                MenuItem(name).onAppear { trace.appeared += 1 }
                            }
                        } label: { Text("Directory") }.id("branch")
                    } label: { Text("Root") }.id("root")
                }.buttonStyle(.plain)
            }
            let root = try XCTUnwrap(host.views(WinUIMenuButtonView.self).first)
            XCTAssertEqual(trace.root, 0)
            XCTAssertEqual(trace.child, 0)
            let identity = swiftomniui_winui_menu_identity_for_testing(root.handle)
            XCTAssertNotEqual(identity, 0)
            swiftomniui_winui_menu_open_for_testing(root.handle)
            host.settle { trace.root == 1 }
            XCTAssertEqual(trace.root, 1)
            XCTAssertEqual(trace.child, 0, "unopened directories must not recursively populate")
            XCTAssertEqual(swiftomniui_winui_menu_identity_for_testing(root.handle), identity)
            host.step()
            host.layOut()
            XCTAssertEqual(trace.child, 0, "initial native focus must not load a closed submenu")
            let branch = try XCTUnwrap(host.runtime.tree.root?.first(id: .manual("branch")))
            XCTAssertTrue(swiftomniui_winui_menu_open_submenu_for_testing(root.handle, branch.mount))
            host.settle { trace.child == 1 }
            XCTAssertEqual(trace.child, 1)
            XCTAssertEqual(trace.appeared, 1)
            XCTAssertEqual(swiftomniui_winui_menu_identity_for_testing(root.handle), identity)
            XCTAssertTrue(host.views(WinUIMenuButtonView.self).first === root)
            entries.wrappedValue = ["First", "Second"]
            host.settle { root.shown.titles.contains("Second") }
            XCTAssertTrue(root.shown.titles.contains("First"))
            XCTAssertTrue(root.shown.titles.contains("Second"))
            XCTAssertEqual(swiftomniui_winui_menu_identity_for_testing(root.handle), identity)
        }
    }

    func testPlainMenuRestoresItsNativeFrameWhenTheStyleChanges() throws {
        try onUIThread {
            let style = State(wrappedValue: ButtonStyleKind.plain)
            let host = WinUIRenderer.running {
                VStack {
                    Menu { MenuItem("Item") } label: { Text("Bound") }
                        .revised { $0.drive(ButtonContract.buttonStyle.token, on: style.projectedValue, mode: .out, kind: .property) }.id("bound-menu")
                    Menu { MenuItem("Item") } label: { Text("Explicit") }
                        .buttonStyle(.plain).id("explicit-menu")
                }
            }
            let menu = try XCTUnwrap(host.view(id: .manual("bound-menu")) as? WinUIMenuButtonView)
            let explicit = try XCTUnwrap(host.view(id: .manual("explicit-menu")) as? WinUIMenuButtonView)
            let properties = ["background", "borderThickness", "padding"]
            let plain = ["#00000000", "0,0,0,0", "0,0,0,0"]
            XCTAssertEqual(properties.map { Self.read(explicit, $0) }, plain, "explicit native plain is the control")
            XCTAssertEqual(properties.map { Self.read(menu, $0) }, plain, "the initial bound style matches")
            style.wrappedValue = .automatic
            host.settle { Self.read(menu, "borderThickness") != "0,0,0,0" }
            XCTAssertNotEqual(Self.read(menu, "borderThickness"), "0,0,0,0")
            XCTAssertNotEqual(Self.read(menu, "padding"), "0,0,0,0")
            style.wrappedValue = .plain
            host.settle { properties.map { Self.read(menu, $0) } == plain }
            XCTAssertEqual(properties.map { Self.read(menu, $0) }, plain, "changing back reaches the native frame")
            XCTAssertTrue(host.view(id: .manual("bound-menu")) === menu)
        }
    }

    @MainActor private static func read(_ view: WinUIView, _ what: String) -> String {
        WinUIStrings.read { swiftomniui_winui_read(view.handle, what, $0, $1) }
    }
}

@MainActor private final class WinUIMenuTrace {
    var root = 0
    var child = 0
    var appeared = 0
}
