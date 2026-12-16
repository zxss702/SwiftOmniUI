//
//  GesturePhase.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

// A closed vocabulary, numbered by SwiftOmniUI: append a case, never insert one.
// Design: docs/design/types/vocabularies.md#written-out-and-appended

/// How far along a continuous gesture is.
public enum GesturePhase: Int32, Sendable {
    /// The gesture has begun. A platform that reports no beginning starts with
    /// `.running`, so a handler reads each report's values rather than relying
    /// on this one.
    case started = 0

    /// The gesture is under way, and this is where it has got to.
    case running = 1

    /// The pointer or fingers have been lifted.
    case completed = 2

    /// The platform took the gesture away - a call arriving, a scroll winning.
    case canceled = 3
}

extension GesturePhase: HostRepresentable {}
