//
//  HostTally.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/24.
//  Update by 知阳 on 2026/10/30.
//

/// What this process's renders came to - the tally a host prints to count leaks.
/// Design: docs/design/core/diagnostics.md#the-tally
@_spi(Host) public struct HostTally: Equatable, Sendable {
    /// How many renders this process made.
    public let renders: Int

    /// How many of them carried nothing.
    public let empty: Int

    /// How many writes asked for no render, with nobody reading them.
    public let refused: Int

    /// How many rendered elements are alive now.
    public let alive: Int
}
