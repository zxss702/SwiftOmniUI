//
//  BorderElementTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `BorderElementContract` on a host: an element stands in the shape the tree gives it, outlined in its colour and
/// width, and changes as the tree changes them - on every element wearing the tier.
@_spi(Host) public enum BorderElementTests: ConformanceFamily {
    public static let name = "BorderElement"

    public static var cases: [ConformanceCase] {
        Specimens.wearing(BorderElementContract.self).flatMap { element in
            [
                Aspects.holds(BorderElementContract.shape, on: element, .rectangle, then: .roundedRectangle(12),
                              with: Words.on(element) + outlined),
                Aspects.holds(BorderElementContract.stroke, on: element, .solidColor(.red), then: .solidColor(.blue),
                              with: Words.on(element) + [Write(BorderElementContract.strokeWidth, 2)]),
                Aspects.holds(BorderElementContract.strokeWidth, on: element, 2, then: 4,
                              with: Words.on(element) + [Write(BorderElementContract.stroke, Brush.solidColor(.red))]),
            ]
        }
    }

    /// An outline to show the shape in: an element that draws nothing shows no shape.
    static var outlined: [any Worn] {
        [Write(BorderElementContract.stroke, Brush.solidColor(.red)), Write(BorderElementContract.strokeWidth, 2)]
    }
}
