//
//  StackBaseTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `StackBaseContract` on a host: a stack keeps its children the spacing apart the tree says, and the spacing the
/// tree changes it to - each case made for every stack.
@_spi(Host) public enum StackBaseTests: ConformanceFamily {
    public static let name = "StackBase"

    public static var cases: [ConformanceCase] {
        Specimens.wearing(StackBaseContract.self).flatMap { element in
            [spaced(element), Aspects.holds(StackBaseContract.spacing, on: element, 4, then: 12)]
        }
    }

    /// A stack's children stand the spacing apart.
    static func spaced(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).keepsItsChildrenItsSpacingApart", proves: [
            Covered(StackBaseContract.spacing, on: element),
        ], needs: [Covered(ButtonContract.clicked)]) { s in
            let wide = State(wrappedValue: false)
            let second = Received<[Double]>()
            s.start {
                VStack {
                    Stacked.stack(element, spacing: wide.wrappedValue ? 20 : 10) {
                        [
                            ColorPicker(.red).frame(width: 20).frame(height: 20),
                            ColorPicker(.blue).frame(width: 20).frame(height: 20).onEvent(ViewContract.frameChanged) { second.values.append($0) },
                        ]
                    }
                    Button("Wider").onClicked { wide.wrappedValue = true }.id("change")
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let along = element == "HStack" ? 0 : 1
            s.settle { second.values.last.map(FrameReport.place)?[along] == 30 }
            s.expect(second.values.last.map(FrameReport.place)?[along], 30, "the first's 20 and the spacing's 10 on")

            try s.perform(.activate, on: s.element("change"))
            s.settle { second.values.last.map(FrameReport.place)?[along] == 40 }
            s.expect(second.values.last.map(FrameReport.place)?[along], 40, "the spacing the tree changed it to")
        }
    }
}

/// A stack of each kind holding views, as a stack's cases need it.
@MainActor enum Stacked {
    /// A stack of `element`'s kind, its children `spacing` apart.
    static func stack(_ element: String, spacing: Double, _ children: () -> [any View]) -> any View {
        let held: [Element] = children().map { $0 }
        if element == "HStack" { return HStack(spacing: spacing) { held } }
        return VStack(spacing: spacing) { held }
    }
}
