//
//  SelectionMode.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/27.
//  Update by 知阳 on 2026/10/30.
//

// A closed vocabulary, numbered by SwiftOmniUI: append a case, never insert one.
// Design: docs/design/types/vocabularies.md#written-out-and-appended

/// How many of an `List`'s items the user can choose - which the type of
/// the binding given to `.selection` says.
public enum SelectionMode: Int32, Sendable {
    /// None: a tap only activates an item.
    case none = 0

    /// One at a time.
    case single = 1

    /// As many as the user likes.
    case multiple = 2
}

extension SelectionMode: HostRepresentable {}
