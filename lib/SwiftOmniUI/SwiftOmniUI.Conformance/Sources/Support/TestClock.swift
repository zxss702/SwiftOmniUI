//
//  TestClock.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

/// A clock a test winds by hand, in milliseconds: a host's display frames run at the time it says.
@MainActor
public final class TestClock {
    /// The time now, in milliseconds.
    public var now = 0.0

    /// A clock at 0.
    public init() {}
}
