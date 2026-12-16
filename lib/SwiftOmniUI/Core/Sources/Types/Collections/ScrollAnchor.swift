//
//  ScrollAnchor.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/27.
//  Update by 知阳 on 2026/10/30.
//

// A closed vocabulary, numbered by SwiftOmniUI: append a case, never insert one.
// Design: docs/design/types/vocabularies.md#written-out-and-appended

/// Where an item scrolled to stands in the view.
public enum ScrollAnchor: Int32, Sendable {
    /// At the start: the top of a list, the leading edge of a row.
    case start = 0

    /// In the middle.
    case center = 1

    /// At the end.
    case end = 2

    /// Wherever it moves least to be wholly in view - nowhere, where it is.
    case nearest = 3
}

extension ScrollAnchor: HostRepresentable {}
