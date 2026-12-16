//
//  LazyHGridTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/11.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `LazyHGridContract` on a host: a lazy grid mounts the items it is told, spaced and flown as the tree says,
/// reporting the ones it realized.
@_spi(Host) public enum LazyHGridTests: ConformanceFamily {
    public static let name = "LazyHGrid"

    public static var cases: [ConformanceCase] {
        [
            Aspects.standsAlone("LazyHGrid"),
            Aspects.holds(LazyHGridContract.items, on: "LazyHGrid", ["a", "b"], then: ["a", "b", "c"]),
            Aspects.holds(LazyHGridContract.columnSpacing, on: "LazyHGrid", 4, then: 8),
            Aspects.holds(LazyHGridContract.rowSpacing, on: "LazyHGrid", 4, then: 8),
            Aspects.holds(LazyHGridContract.flowRows, on: "LazyHGrid", [GridItem()], then: [GridItem(), GridItem()]),
            Realized.heard(on: "LazyHGrid", items: LazyHGridContract.items, LazyHGridContract.realizedChanged),
        ]
    }
}
