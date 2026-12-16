//
//  FrameClock.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/3.
//

@_spi(Host) import SwiftOmniUICore

/// The runtime's one frame signal and its one timebase; a toolkit's display link drives it.
/// Design: docs/design/host/runtime.md#one-frame
@_spi(Host) @MainActor public protocol FrameClock: AnyObject {
    /// The runtime's time, in milliseconds on one monotonic clock.
    var now: () -> Double { get }

    /// Whether something holds the clock; frames come only while it does.
    var held: Bool { get set }

    /// What each display frame runs, at its time.
    var onFrame: ((Double) -> Void)? { get set }

    /// Whether the clock is driven by a live display link (where real wall-clock
    /// time elapses during synchronous view creation and layout) rather than a
    /// deterministic test clock.
    var isLive: Bool { get }
}

@_spi(Host) public extension FrameClock {
    var isLive: Bool { false }
}
