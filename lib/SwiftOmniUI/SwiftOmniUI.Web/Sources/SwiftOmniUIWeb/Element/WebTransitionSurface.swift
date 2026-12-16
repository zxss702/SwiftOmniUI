//
//  WebTransitionSurface.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// What the Web host moves frame by frame: the host layer's surface, less the window the browser keeps.
/// Design: docs/design/platforms/web/runtime.md#motion
@MainActor
enum WebTransitionSurface {
    static func presents(_ property: Prop, on type: NodeType) -> Bool {
        TransitionSurface.presents(property, on: type, atRest: atRest)
    }

    static let atRest: [NodeType: Set<Prop>] = [.windowScene: [.x, .y, .width, .height]]
}
