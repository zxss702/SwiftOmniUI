//
//  ApplicationPhase.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

// A closed vocabulary, numbered by SwiftOmniUI: append a case, never insert one.
// Design: docs/design/types/vocabularies.md#written-out-and-appended

/// Where the application stands - in front, showing behind another
/// application, or out of sight. The host derives it from native application
/// and window events.
public enum ApplicationPhase: Int32, Sendable {
    /// One of its windows is the one in use.
    case active = 0

    /// Its windows are showing, and another application is in front.
    case inactive = 1

    /// None of its windows can be seen - it is hidden, or in the background.
    case background = 2
}
