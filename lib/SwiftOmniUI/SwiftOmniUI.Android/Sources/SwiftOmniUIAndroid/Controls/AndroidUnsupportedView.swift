//
//  AndroidUnsupportedView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIAndroid

/// The view for a control this host does not present yet: its name in red, where it belongs.
@MainActor
final class AndroidUnsupportedView: AndroidTextView {
    init(_ type: NodeType) {
        super.init { _ in Java.new(JavaAPI.textView, JavaAPI.newTextView, .object(AndroidRenderer.context)) }
        setText("Android: unsupported \(type.name)")
        Java.call(reference, JavaAPI.setTextColor, .int(Int32(bitPattern: 0xFFD3_2F2F)))
    }
}
