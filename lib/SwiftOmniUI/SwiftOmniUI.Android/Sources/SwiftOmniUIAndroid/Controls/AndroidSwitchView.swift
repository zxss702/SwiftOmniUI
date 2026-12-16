//
//  AndroidSwitchView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIAndroid

/// A Switch: an `android.widget.Switch`.
@MainActor
final class AndroidSwitchView: AndroidToggleView {
    init() {
        super.init { _ in Java.new(JavaAPI.switchView, JavaAPI.newSwitch, .object(AndroidRenderer.context)) }
    }
}
