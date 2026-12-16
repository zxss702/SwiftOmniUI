//
//  GTKTransitionSurface.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// What the GTK host moves frame by frame: the host layer's surface (`TransitionSurface`), less what GTK paints only
/// at rest, which arrives at once.
/// Design: docs/design/platforms/gtk/animation.md#what-moves
@MainActor
enum GTKTransitionSurface {
    /// Whether the host moves `property` on an element of `type`.
    static func presents(_ property: Prop, on type: NodeType) -> Bool {
        TransitionSurface.presents(property, on: type, atRest: atRest)
    }

    /// What a class of the host's style sheet paints - a class a value, which a value on its way would add every
    /// frame - and a window's place and size, which the desktop keeps.
    static let atRest: [NodeType: Set<Prop>] = [
        .text: [.contentPadding, .background],
        .button: [.contentPadding, .background, .stroke, .strokeWidth, .shape],
        .textField: [.fontSize, .foregroundStyle, .placeholderColor],
        .searchField: [.fontSize, .foregroundStyle, .placeholderColor],
        .textEditor: [.fontSize, .foregroundStyle, .placeholderColor],
        .slider: [.tint],
        .navigationStack: [.barBackgroundColor, .barForegroundColor],
        .tabView: [.barBackgroundColor],
        .titleBar: [.background, .barForegroundColor],
        .windowScene: [.x, .y, .width, .height],
    ]
}
