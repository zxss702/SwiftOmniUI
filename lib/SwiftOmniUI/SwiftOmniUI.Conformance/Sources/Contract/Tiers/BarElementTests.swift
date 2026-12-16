//
//  BarElementTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `BarElementContract` on a host: an arrangement's bar stands on the colour the tree gives it, and the colour the
/// tree changes it to - on every element wearing the tier.
@_spi(Host) public enum BarElementTests: ConformanceFamily {
    public static let name = "BarElement"

    public static var cases: [ConformanceCase] {
        Aspects.holdsOnEveryWearer(BarElementContract.barBackgroundColor, .steelBlue, then: .firebrick)
    }
}
