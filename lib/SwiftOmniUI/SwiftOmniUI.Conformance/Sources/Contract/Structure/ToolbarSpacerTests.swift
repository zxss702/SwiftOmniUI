// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `ToolbarSpacerContract` on a host: a toolbar's spacer takes the room its variant says, placed among the bar's
/// groups where the tree puts it.
@_spi(Host) public enum ToolbarSpacerTests: ConformanceFamily {
    public static let name = "ToolbarSpacer"

    public static var cases: [ConformanceCase] {
        [
            ConformanceCase("aSpacerStandsOnTheBar", proves: [
                Covered(member: nil, element: "ToolbarSpacer", tier: nil),
            ]) { s in
                s.start { Specimens.page("ToolbarSpacer") }
                s.settle { !s.elements(ofType: ToolbarSpacerContract.nodeType).isEmpty }
                s.expect(s.elements(ofType: ToolbarSpacerContract.nodeType).isEmpty, false,
                         "standing on the page's bar")
            },
            ConformanceCase("ToolbarSpacer.placement.holdsWhatTheTreeGivesAndChanges", proves: [
                Covered(ToolbarSpacerContract.placement),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let placement = State(wrappedValue: ToolbarItemPlacement.overflow)
                s.start {
                    VStack {
                        Text("Row").toolbar {
                            ToolbarItem("Before", placement: .primaryAction) {}
                            ToolbarSpacer(.fixed, placement: placement.wrappedValue)
                            ToolbarItem("After", placement: .primaryAction) {}
                            ToolbarItem("Overflow", placement: .overflow) {}
                        }
                        Button("Move spacer").onClicked { placement.wrappedValue = .primaryAction }.id("move")
                    }
                }
                let spacer = try s.element(ofType: ToolbarSpacerContract.nodeType)
                @MainActor func occupies(_ wanted: ToolbarItemPlacement) throws -> Bool {
                    if let observed = try s.driver.toolbarSpacerIsInOverflow(spacer) { return observed == (wanted == .overflow) }
                    return try s.held(ToolbarSpacerContract.placement, on: spacer) == wanted
                }
                s.settle { (try? occupies(.overflow)) == true }
                s.expect(try occupies(.overflow), true, "the spacer belongs to overflow and takes no space between the primary actions")
                try s.perform(.activate, on: s.element("move"))
                s.settle { (try? occupies(.primaryAction)) == true }
                s.expect(try occupies(.primaryAction), true, "the spacer takes native room between the two primary actions")
                s.expect(try s.element(ofType: ToolbarSpacerContract.nodeType) === spacer, true)
            },
            Aspects.holds(ToolbarSpacerContract.variant, on: "ToolbarSpacer", .fixed, then: .flexible),
        ]
    }
}
