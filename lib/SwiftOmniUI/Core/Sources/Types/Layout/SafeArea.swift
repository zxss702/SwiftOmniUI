//
//  SafeArea.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// A closed vocabulary, numbered by SwiftOmniUI: append a case, never insert one.
// Design: docs/design/types/vocabularies.md#written-out-and-appended

/// What one edge of a layout stays clear of on the screen's unsafe strip -
/// the notch, the bars, the on-screen keyboard.
///
/// Phones and tablets have such strips, and a desktop window may have one
/// under its toolbar; where a platform has none, this does nothing. A layout
/// defaults to `.container` - see `ignoresSafeArea`.
public enum SafeArea: Int32, Sendable {
    /// Edge to edge: content may run under the notch, the bars and the
    /// keyboard.
    case none = 0

    /// Clear of the on-screen keyboard, under everything else.
    case keyboard = 1

    /// Clear of the bars and the notch, under the keyboard. What a layout
    /// does when nothing is said.
    case container = 2

    /// Clear of everything - bars, notch and keyboard alike.
    case all = 3
}

extension SafeArea: HostRepresentable {}
