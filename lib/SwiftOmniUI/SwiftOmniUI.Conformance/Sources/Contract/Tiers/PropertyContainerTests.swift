//
//  PropertyContainerTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `PropertyContainerContract` on a host: the name automation finds an element by is the one the tree gives it, and
/// the one the tree changes it to - on every element wearing the tier.
@_spi(Host) public enum PropertyContainerTests: ConformanceFamily {
    public static let name = "PropertyContainer"

    public static var cases: [ConformanceCase] {
        Aspects.holdsOnEveryWearer(PropertyContainerContract.accessibilityIdentifier, "conformance.first", then: "conformance.second")
    }
}
