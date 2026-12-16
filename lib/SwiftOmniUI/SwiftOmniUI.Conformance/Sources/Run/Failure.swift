//
//  Failure.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

/// A case's expectation that did not hold, where the case wrote it.
public struct Failure: Equatable, Sendable {
    /// What was expected and what came.
    public let message: String

    /// The file and the line of the expectation.
    public let file: StaticString
    public let line: UInt

    public static func == (lhs: Failure, rhs: Failure) -> Bool {
        lhs.message == rhs.message && lhs.line == rhs.line && "\(lhs.file)" == "\(rhs.file)"
    }
}
