//
//  ItemsLayout+Axis.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/27.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

extension ItemsLayout {
    /// Whether the items run across - a row, which scrolls sideways and whose items ask for their width.
    @_spi(Host) public var isAcross: Bool {
        if case .row = self { return true }
        return false
    }
}
