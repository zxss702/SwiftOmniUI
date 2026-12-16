//
//  ReturnKey.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// A closed vocabulary, numbered by SwiftOmniUI: append a case, never insert one.
// Design: docs/design/types/vocabularies.md#written-out-and-appended

/// The label on the keyboard's return key.
public enum ReturnKey: Int32, Sendable {
    /// Whatever the platform calls it.
    case `default` = 0

    /// "Done".
    case done = 1

    /// "Go".
    case go = 2

    /// "Next", for a field with another after it.
    case next = 3

    /// "Search".
    case search = 4

    /// "Send".
    case send = 5
}

extension ReturnKey: HostRepresentable {}
