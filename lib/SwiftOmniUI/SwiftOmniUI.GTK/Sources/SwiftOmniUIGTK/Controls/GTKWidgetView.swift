//
//  GTKWidgetView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

/// A widget of GTK's own that the host makes for an arrangement - a navigation view, a split view - held as a view
/// so a SwiftOmniUI panel places it.
@MainActor
final class GTKWidgetView: GTKView {
    init(_ make: () -> GTKWidget?) {
        super.init { _ in make() }
    }
}
