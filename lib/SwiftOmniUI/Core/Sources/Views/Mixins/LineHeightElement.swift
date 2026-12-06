// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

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

