//
//  Theme.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

// A closed vocabulary, numbered by SwiftOmniUI: append a case, never insert one.
// Design: docs/design/types/vocabularies.md#written-out-and-appended

/// Which look the system asked for.
public enum ColorScheme: Int32, Sendable {
    /// The system did not say.
    case system = 0

    /// Light.
    case light = 1

    /// Dark.
    case dark = 2
}
