//
//  LineCap.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// A closed vocabulary, numbered by SwiftOmniUI: append a case, never insert one.
// Design: docs/design/types/vocabularies.md#written-out-and-appended

/// How the end of an open line is drawn.
public enum LineCap: Int32, Sendable {
    /// Cut off square at the end point. The default.
    case flat = 0

    /// A half-circle beyond the end point, so the line looks rounded off.
    case round = 1

    /// A square beyond the end point - the same shape as `.flat`, half a stroke
    /// further along.
    case square = 2
}

extension LineCap: HostRepresentable {}

extension LineCap {
    /// `.flat`, as SwiftUI names it - the same member.
    public static var butt: LineCap { .flat }
}
