//
//  HStackTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/11/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `HStackContract` on a host: a horizontal stack stands its children side by side, in the order the tree gives them,
/// and a child the tree takes away leaves its room to the next.
@_spi(Host) public enum HStackTests: ConformanceFamily {
    public static let name = "HStack"

    public static var cases: [ConformanceCase] {
        [
            Aspects.standsAlone("HStack"),
            ConformanceCase("itsChildrenStandSideBySideInTheirOrder", proves: [
                Covered(HStackContract.self),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let both = State(wrappedValue: true)
                let second = Received<[Double]>()
                s.start {
                    VStack {
                        HStack(spacing: 0) {
                            if both.wrappedValue { ColorPicker(.red).frame(width: 30).frame(height: 20).id("first") }
                            ColorPicker(.blue).frame(width: 40).frame(height: 20)
                                .onEvent(ViewContract.frameChanged) { second.values.append($0) }
                                .id("second")
                        }
                        Button("Take").onClicked { both.wrappedValue = false }.id("change")
                    }
                    .horizontalAlignment(.start)
                    .verticalAlignment(.start)
                }
                s.settle { second.values.last.map(FrameReport.place) == [30, 0, 40, 20] }
                s.expect(second.values.last.map(FrameReport.place), [30, 0, 40, 20], "beside the first")

                try s.perform(.activate, on: s.element("change"))
                s.settle { second.values.last.map(FrameReport.place) == [0, 0, 40, 20] }
                s.expect(second.values.last.map(FrameReport.place), [0, 0, 40, 20], "in the room the first left")
            },
        ]
    }
}
