//
//  ScrollBarVisibility.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// A closed vocabulary, numbered by SwiftOmniUI: append a case, never insert one.
// Design: docs/design/types/vocabularies.md#written-out-and-appended

/// When the scroll bars are drawn - what `.scrollIndicators` takes.
public enum ScrollIndicatorVisibility: Int32, Sendable {
    /// As the platform sees fit.
    case automatic = 0

    /// Always shown.
    case visible = 1

    /// Never shown, though it still scrolls.
    case hidden = 2
}

extension ScrollIndicatorVisibility: HostRepresentable {}
