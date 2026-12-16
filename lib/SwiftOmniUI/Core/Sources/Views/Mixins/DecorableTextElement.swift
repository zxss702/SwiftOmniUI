//
//  DecorableTextElement.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/25.
//  Update by 知阳 on 2026/12/7.
//

/// A line under the text, through it, or both - worn by `Text` and
/// `TextSpan`.
@preconcurrency @MainActor public protocol DecorableTextElement: PropertyContainer {}

extension DecorableTextElement {
    /// A line under the text, through it, or both.
    ///
    ///     Text("Sold out").textDecorations(.strikethrough)
    package func textDecorations(_ value: TextDecorations) -> Modified {
        setValue(DecorableTextElementContract.textDecorations, value)
    }

    /// A line under the text - the SwiftUI spelling.
    ///
    ///     Text("Read more").underline()
    public func underline(_ isActive: Bool = true) -> Modified {
        var worn = node.props[.textDecorations].flatMap(TextDecorations.init(propValue:)) ?? .none
        if isActive { worn.insert(.underline) } else { worn.remove(.underline) }
        return textDecorations(worn)
    }

    /// A line through the text - the SwiftUI spelling.
    public func strikethrough(_ isActive: Bool = true) -> Modified {
        var worn = node.props[.textDecorations].flatMap(TextDecorations.init(propValue:)) ?? .none
        if isActive { worn.insert(.strikethrough) } else { worn.remove(.strikethrough) }
        return textDecorations(worn)
    }
}

