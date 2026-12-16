//
//  AndroidRegistrations+Text.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension AndroidRegistrations {
    /// A Text: a `TextView` - its words, how they break and stand, and the space between the letters.
    /// Runs of words in a label's spans are its element's to lay down, as its children.
    static func text(_ registry: Registry<AndroidView>) {
        registry.add(TextContract.self, create: { _ in AndroidLabelView() }) { label in
            label.applies(TextMembers.members) { view, values in applyText(view, values) }
            label.applies([TextContract.lineBreak, TextContract.lineLimit]) { view, values in
                view.setLines(
                    breaking: values[TextContract.lineBreak] ?? .wordWrap,
                    maximum: values[TextContract.lineLimit])
            }
            label.applies([
                TextAlignmentElementContract.multilineTextAlignment,
                TextAlignmentElementContract.verticalTextAlignment,
            ]) { view, values in
                view.setAlignment(
                    horizontal: values[TextAlignmentElementContract.multilineTextAlignment] ?? .start,
                    vertical: values[TextAlignmentElementContract.verticalTextAlignment] ?? .start)
            }
            label.property(TextStyleElementContract.characterSpacing) { view, spacing in
                view.setLetterSpacing(spacing ?? 0)
            }
            label.property(LineHeightElementContract.lineHeight) { view, height in view.setLineHeight(height) }
            label.property(DecorableTextElementContract.textDecorations) { view, decorations in
                view.setDecorations(decorations)
            }
        }
    }
}
