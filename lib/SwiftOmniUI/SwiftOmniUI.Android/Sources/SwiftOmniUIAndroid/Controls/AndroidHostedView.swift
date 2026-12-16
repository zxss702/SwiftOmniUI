//
//  AndroidHostedView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/27.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// An element of the application's own: the Android view its control made, placed and shown as the host's own
/// views are, measured by its own `onMeasure`.
/// Design: docs/design/platforms/android/runtime.md#the-applications-own-controls
@MainActor
final class AndroidHostedView<Control: AndroidControl>: AndroidView {
    /// The application's control.
    let control: Control

    init(_ control: Control) {
        self.control = control
        super.init { _ in control.view }
    }
}
