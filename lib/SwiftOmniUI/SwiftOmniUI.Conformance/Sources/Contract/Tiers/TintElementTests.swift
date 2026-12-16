//
//  TintElementTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `TintElementContract` on a host: a control wears the tint the tree gives it where the platform shows its accent,
/// and the tint the tree changes it to - on every element wearing the tier.
@_spi(Host) public enum TintElementTests: ConformanceFamily {
    public static let name = "TintElement"

    public static var cases: [ConformanceCase] {
        Aspects.holdsOnEveryWearer(TintElementContract.tint, .red, then: .blue)
    }
}
