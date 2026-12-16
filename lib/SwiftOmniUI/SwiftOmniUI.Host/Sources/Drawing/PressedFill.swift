//
//  PressedFill.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

/// How opaque a control's own fill - a button's background, an accent - is drawn as the user reaches for it, the
/// same on every host drawing that fill itself: a little fainter under the pointer, fainter still pressed.
/// Design: docs/design/host/layout.md#a-box
@_spi(Host) public enum PressedFill {
    /// The share of its opacity a fill keeps under the pointer.
    public static let underPointer = 0.9

    /// The share of its opacity a fill keeps pressed.
    public static let pressed = 0.8
}
