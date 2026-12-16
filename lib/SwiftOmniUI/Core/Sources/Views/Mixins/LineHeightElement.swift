//
//  LineHeightElement.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/25.
//  Update by 知阳 on 2026/12/7.
//

/// The height of a text line, relative to the font's own - worn by `Text`
/// and `TextSpan`.
@preconcurrency @MainActor public protocol LineHeightElement: PropertyContainer {}

extension LineHeightElement {

    /// Extra space between every pair of lines, in device units - the SwiftUI
    /// spelling.
    ///
    ///     Text(lyrics).lineSpacing(8)
    public func lineSpacing(_ value: Double) -> Modified {
        modified { $0.writeOrInherit(LineHeightElementContract.lineSpacing, value) }
    }
}

