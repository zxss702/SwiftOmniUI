//
//  WinUIValueView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/4.
//

import CSwiftOmniUIWinUI

/// A control that holds one number the user moves - a WinUI `Slider` or `NumberBox` - whose move reaches Swift
/// through the relay.
@MainActor
class WinUIValueView: WinUIView {
    override var isPlatformViewOverlay: Bool { true }
    override var takesDirection: Bool { true }

    /// What the control does when its value moves, handed the value it stands at.
    var onValueChanged: ((Double) -> Void)?

    override func detach() {
        super.detach()
        onValueChanged = nil
    }

    override func prepareForRecycle() {
        onValueChanged = nil
        super.prepareForRecycle()
    }
}
