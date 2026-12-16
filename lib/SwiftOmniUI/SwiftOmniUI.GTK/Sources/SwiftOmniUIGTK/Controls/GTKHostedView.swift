//
//  GTKHostedView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

import CSwiftOmniUIGTK

/// A control of the application's own, standing in the tree as a view of this host: its widget placed, sized and
/// shown like any other, the control held for as long as its element lives.
@MainActor
final class GTKHostedView<Control: GTKControl>: GTKView {
    /// The application's control.
    let control: Control

    init(_ control: Control) {
        self.control = control
        super.init { _ in control.widget }
    }
}
