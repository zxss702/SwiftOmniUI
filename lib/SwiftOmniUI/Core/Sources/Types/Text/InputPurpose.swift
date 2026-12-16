//
//  InputPurpose.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// A closed vocabulary, numbered by SwiftOmniUI: append a case, never insert one.
// Design: docs/design/types/vocabularies.md#written-out-and-appended

/// What a text input is for, which picks the on-screen keyboard the platform
/// offers.
public enum InputPurpose: Int32, Sendable {
    /// Whatever the platform offers, with its own correction and capitalization.
    case `default` = 0

    /// The default one with no correction, capitalization or suggestions.
    case plain = 1

    /// Set up for conversation - emoji, and no autocorrection getting in the way.
    case chat = 2

    /// With @ and . to hand.
    case email = 3

    /// Digits only.
    case numeric = 4

    /// A phone dialler's keypad.
    case telephone = 5

    /// General text, with the platform's spellcheck and capitalization.
    case text = 6

    /// With / and .com to hand.
    case url = 7
}

extension InputPurpose: HostRepresentable {}
