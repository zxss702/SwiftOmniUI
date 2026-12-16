//
//  ConformanceFamily.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

/// Cases of one kind - toggles, values, fields - which a host's suite runs as one test.
@_spi(Host) @MainActor public protocol ConformanceFamily: SendableMetatype {
    /// The family's name, as its cases are reported under it.
    static var name: String { get }

    /// Its cases, in order.
    static var cases: [ConformanceCase] { get }
}
