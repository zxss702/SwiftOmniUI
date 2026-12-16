//
//  WebUnsupportedView.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// An element no registration makes yet: its name, in the page's colour for errors, where it belongs.
@MainActor
final class WebUnsupportedView: WebDOMView {
    init(_ type: NodeType) {
        super.init(tag: "span")
        attribute("class", "swiftomniui-unsupported")
        WebRelay.setText(node, "Web: unsupported \(type.name)")
    }
}
