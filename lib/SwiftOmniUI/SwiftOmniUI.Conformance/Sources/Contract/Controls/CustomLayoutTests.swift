//
//  CustomLayoutTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/11.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `CustomLayoutContract` on a host: an application's own layout stands its children where its arithmetic puts them.
@_spi(Host) public enum CustomLayoutTests: ConformanceFamily {
    public static let name = "CustomLayout"

    public static var cases: [ConformanceCase] {
        [Aspects.standsAlone("CustomLayout")]
    }
}
