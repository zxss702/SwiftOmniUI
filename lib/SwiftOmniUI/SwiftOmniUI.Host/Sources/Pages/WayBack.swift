//
//  WayBack.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

/// A way back a window offers the user, the same on every host: a stack's top page going, or the top sheet.
/// Design: docs/design/host/pages.md#the-way-back
@_spi(Host) public enum WayBack {
    /// The top page of the stack goes.
    case pop(MountedElement)

    /// The top sheet goes, `remaining` staying.
    case dismissSheet(remaining: Int)
}
