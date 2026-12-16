//
//  WebWordsView.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// A view showing words in a look: a text, a button.
@MainActor
protocol WebWordsView: WebDOMView {
    func setText(_ text: String)
}

extension WebWordsView {
    func setText(_ text: String) {
        WebRelay.setText(node, text)
    }

    /// The words' font and colour; what the look leaves unsaid is the page's.
    /// Design: docs/design/platforms/web/controls.md#words
    func setLook(_ look: TextLook) {
        for (name, value) in WebCSS.font(look) { style(name, value) }
    }
}
