//
//  TextAlignmentElementTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `TextAlignmentElementContract` on a host: words stand across and down their room where the tree aligns them, and
/// move as the tree changes it - on every element wearing the tier.
@_spi(Host) public enum TextAlignmentElementTests: ConformanceFamily {
    public static let name = "TextAlignmentElement"

    public static var cases: [ConformanceCase] {
        Specimens.wearing(TextAlignmentElementContract.self).flatMap { element in
            [
                Aspects.holds(TextAlignmentElementContract.multilineTextAlignment, on: element, .start, then: .center,
                              with: Words.on(element)),
                Aspects.holds(TextAlignmentElementContract.verticalTextAlignment, on: element, .start, then: .end,
                              with: Words.on(element)),
            ]
        }
    }
}
