//
//  WinUIToggleView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A control that is on or off - a WinUI `ToggleSwitch`, `CheckBox` or `RadioButton` - whose turn reaches Swift
/// through the relay.
/// Design: docs/design/platforms/winui/controls.md#on-or-off
@MainActor
class WinUIToggleView: WinUIView {
    override var isPlatformViewOverlay: Bool { true }
    override var takesDirection: Bool { true }

    /// What the control does when the user turns it.
    var onToggled: ((Bool) -> Void)?

    override func toggled(_ on: Bool) {
        onToggled?(on)
    }

    /// Whether the control stands on.
    var isOn: Bool { swiftomniui_winui_toggle_is_on(handle) }

    /// Turns the control on or off.
    func setOn(_ on: Bool) {
        swiftomniui_winui_toggle_set_on(handle, on)
    }

    /// What the control is drawn over; nil for WinUI's own.
    func setBackground(_ value: HostValue?) {
        let brush = WinUIBrush(value)
        paint("background", followsSize: brush.followsSize) { [handle] size in
            brush.withRelayBrush(over: size) { swiftomniui_winui_toggle_set_background(handle, $0) }
        }
    }

    override func detach() {
        super.detach()
        onToggled = nil
    }

    override func prepareForRecycle() {
        // Nil the handler first so turning off reports nothing to the old element.
        onToggled = nil
        setOn(false)
        super.prepareForRecycle()
    }
}
