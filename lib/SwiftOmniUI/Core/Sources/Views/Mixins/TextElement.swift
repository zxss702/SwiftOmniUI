//
//  TextElement.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/25.
//  Update by 知阳 on 2026/12/7.
//

/// A control whose text is a property: everything `TextStyleElement` has,
/// plus the text itself.
@preconcurrency @MainActor public protocol TextElement: TextStyleElement {}

extension TextElement {
    /// What the control says. Usually given in the initializer instead -
    /// `Text("Total")` - and this is the way to change it in a style.
    package func text(_ value: String) -> Modified { setValue(TextElementContract.text, value) }

    /// Whether the letters are drawn as written or in one case throughout.
    ///
    ///     Text("total").textCase(.uppercase)
    public func textCase(_ value: TextCase) -> Modified {
        setValue(TextElementContract.textCase, value)
    }
}
