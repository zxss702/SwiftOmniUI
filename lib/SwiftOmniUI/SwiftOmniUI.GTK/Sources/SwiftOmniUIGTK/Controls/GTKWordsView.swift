//
//  GTKWordsView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// A view showing words: a label, a button's caption - its words and how they look.
/// Design: docs/design/platforms/gtk/controls.md#words
@MainActor
protocol GTKWordsView: GTKView {
    func setText(_ text: String)
    func setLook(_ change: (inout TextLook) -> Void)
}

extension GTKTextView: GTKWordsView {}
extension GTKButtonView: GTKWordsView {}
