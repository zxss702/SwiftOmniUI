//
//  ScrollContentElementTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/11.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `ScrollContentElementContract` on a host: a scrollable's content stands on the background the tree gives it, and
/// the one the tree changes it to - on every element wearing the tier.
@_spi(Host) public enum ScrollContentElementTests: ConformanceFamily {
    public static let name = "ScrollContentElement"

    public static var cases: [ConformanceCase] {
        Aspects.holdsOnEveryWearer(ScrollContentElementContract.scrollContentBackground, .hidden, then: .visible)
    }
}
