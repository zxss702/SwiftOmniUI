//
//  WinUICheckBoxView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

import CSwiftOmniUIWinUI

/// A CheckBox: a WinUI `CheckBox` with no caption, the box alone.
@MainActor
final class WinUICheckBoxView: WinUIToggleView {
    init() {
        super.init { number in swiftomniui_winui_check_box_make(number) }
    }
}
