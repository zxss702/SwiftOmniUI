//
//  DecorableTextElementTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `DecorableTextElementContract` on a host: words stand underlined or struck through as the tree says, and as the
/// tree changes it - on every element wearing the tier.
@_spi(Host) public enum DecorableTextElementTests: ConformanceFamily {
    public static let name = "DecorableTextElement"

    public static var cases: [ConformanceCase] {
        Specimens.wearing(DecorableTextElementContract.self).map { element in
            Aspects.holds(DecorableTextElementContract.textDecorations, on: element, .underline, then: .strikethrough,
                          with: Words.on(element))
        }
    }
}
