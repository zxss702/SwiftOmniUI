//
//  WinUISwitchView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

import CSwiftOmniUIWinUI

/// A Switch: a WinUI `ToggleSwitch`.
@MainActor
final class WinUISwitchView: WinUIToggleView {
    init() {
        super.init { number in swiftomniui_winui_switch_make(number) }
    }
}
