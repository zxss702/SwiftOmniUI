//
//  TextAlignment.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// A closed vocabulary, numbered by SwiftOmniUI: append a case, never insert one.
// Design: docs/design/types/vocabularies.md#written-out-and-appended

/// Where text sits inside the space its own control was given.
///
/// What `.multilineTextAlignment` and `.verticalTextAlignment` take. NOT
/// `.horizontalAlignment`, which moves the whole control inside its layout: a
/// label centred with this one still occupies the same box.
public enum TextAlignment: Int32, Sendable {
    /// Against the near edge - the left in a left-to-right language.
    case start = 0

    /// Centred.
    case center = 1

    /// Against the far edge.
    case end = 2
}

extension TextAlignment: HostRepresentable {}

extension TextAlignment {
    /// `start`, spelled the SwiftUI way.
    public static var leading: TextAlignment { .start }

    /// `end`, spelled the SwiftUI way.
    public static var trailing: TextAlignment { .end }
}
