//
//  WinUIFrameClock.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/3.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI
import WinSDK

/// The frame clock: the frames WinUI composes, through `CompositionTarget.Rendering`, subscribed while held.
/// Design: docs/design/platforms/winui/runtime.md#one-frame
@MainActor
final class WinUIFrameClock: FrameClock {
    /// The runtime's time, in milliseconds on the performance counter.
    let now: () -> Double

    /// What a frame does, handed that frame's time.
    var onFrame: ((Double) -> Void)?
    private(set) var renderingTime: Double?
    /// The reported display cadence, distinct from repeated XAML callbacks
    /// arriving inside one physical refresh interval.
    var refreshInterval = 0.0

    /// Whether something holds the clock. Frames come only while it does.
    var held = false {
        didSet {
            if held != oldValue, ticksWithWinUI {
                swiftomniui_winui_hold_frames(held)
            }
        }
    }

    /// Whether WinUI's composed frames drive the clock; a clock a test winds gets its frames from the test.
    let ticksWithWinUI: Bool

    var isLive: Bool { ticksWithWinUI }

    /// The one clock, which the relay's frame reaches.
    static var current: WinUIFrameClock?

    /// A clock on the performance counter, whose frames are WinUI's.
    convenience init() {
        self.init(now: WinUIFrameClock.monotonic, ticksWithWinUI: true)
    }

    /// A clock telling `now`'s time, its frames WinUI's where `ticksWithWinUI`, and otherwise whoever tells its time.
    /// A new clock holds nothing: the frames a clock before it held are let go.
    init(now: @escaping () -> Double, ticksWithWinUI: Bool) {
        self.now = now
        self.ticksWithWinUI = ticksWithWinUI
        Self.current = self
        swiftomniui_winui_hold_frames(false)
    }

    /// A frame WinUI composes: the frame's work at this moment, on a clock WinUI's frames drive.
    func frame(renderingTime: Double) {
        guard held, ticksWithWinUI else { return }
        guard self.renderingTime != renderingTime else { return }
        self.renderingTime = renderingTime
        onFrame?(now())
    }

    /// Milliseconds on the performance counter.
    nonisolated static func monotonic() -> Double {
        var count = LARGE_INTEGER()
        var frequency = LARGE_INTEGER()
        QueryPerformanceCounter(&count)
        QueryPerformanceFrequency(&frequency)
        return Double(count.QuadPart) * 1_000 / Double(frequency.QuadPart)
    }
}
