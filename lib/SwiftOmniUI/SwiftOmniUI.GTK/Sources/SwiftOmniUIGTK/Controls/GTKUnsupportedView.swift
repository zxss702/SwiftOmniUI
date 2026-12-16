//
//  GTKUnsupportedView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIGTK

/// The view for a control this host does not present yet: its name in libadwaita's error colour, where it belongs.
@MainActor
final class GTKUnsupportedView: GTKTextView {
    init(_ type: NodeType) {
        super.init()
        setText("GTK: unsupported \(type.name)")
        gtk_widget_add_css_class(widget, "error")
    }
}
