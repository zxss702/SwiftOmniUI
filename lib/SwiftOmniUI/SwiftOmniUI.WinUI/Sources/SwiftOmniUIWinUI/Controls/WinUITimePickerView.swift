//
//  WinUITimePickerView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A TimePicker: WinUI's `TimePicker`, in the user's clock.
/// Design: docs/design/platforms/winui/controls.md#a-day-and-a-time
@MainActor
final class WinUITimePickerView: WinUIView {
    override var isPlatformViewOverlay: Bool { true }
    override var takesDirection: Bool { true }

    /// What the picker does as the user picks a time.
    var onChosen: ((ClockTime) -> Void)?

    init() {
        super.init { number in swiftomniui_winui_time_make(number) }
    }

    /// The time shown, added up from midnight around the day (`CalendarArithmetic`); nil for none.
    func setTime(_ time: ClockTime?) {
        let clock = time.map(CalendarArithmetic.clock)
        swiftomniui_winui_time_set(
            handle, clock != nil, Int32(clamping: clock?.hour ?? 0), Int32(clamping: clock?.minute ?? 0))
    }

    /// The time WinUI shows; nil for none.
    var time: ClockTime? {
        var parts: [Int32] = [0, 0]
        guard swiftomniui_winui_time(handle, &parts) else { return nil }
        return ClockTime(hour: Int(parts[0]), minute: Int(parts[1]))
    }

    override func picked(_ first: Int32, _ second: Int32, _ third: Int32) {
        onChosen?(ClockTime(hour: Int(first), minute: Int(second)))
    }

    override func detach() {
        super.detach()
        onChosen = nil
    }
}
