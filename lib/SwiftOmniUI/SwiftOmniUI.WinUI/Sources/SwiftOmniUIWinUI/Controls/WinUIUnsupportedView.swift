//
//  WinUIUnsupportedView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// The view for a control this host does not present yet: its name in red, where it belongs.
@MainActor
final class WinUIUnsupportedView: WinUITextView {
    init(_ type: NodeType) {
        super.init()
        setText("WinUI: unsupported \(type.name)")
        setForeground(.color(red: 0xD3, green: 0x2F, blue: 0x2F, alpha: 0xFF))
    }
}
