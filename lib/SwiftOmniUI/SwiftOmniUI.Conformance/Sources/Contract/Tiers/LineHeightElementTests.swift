// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `LineHeightElementContract` on a host: words stand as far apart line from line as the tree says, and as the tree
/// changes it - on every element wearing the tier.
@_spi(Host) public enum LineHeightElementTests: ConformanceFamily {
    public static let name = "LineHeightElement"

    public static var cases: [ConformanceCase] {
        Specimens.wearing(LineHeightElementContract.self).flatMap { element in
            let spacedWords: [any Worn]
            #if os(Windows)
            // Additive spacing is visible only between two native lines.
            spacedWords = element == "Text" ? [Write(TextElementContract.text, "First line\nSecond line")] : Words.on(element)
            #else
            spacedWords = Words.on(element)
            #endif
            return [
                Aspects.holds(LineHeightElementContract.lineHeight, on: element, 1, then: 1.5, with: Words.on(element)),
                Aspects.holds(LineHeightElementContract.lineSpacing, on: element, 0, then: 4, with: spacedWords),
            ]
        }
    }
}
