//
//  TextDecorations.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// A flag set, its bits numbered by SwiftOmniUI: append a flag, never insert one.
// Design: docs/design/types/vocabularies.md#flag-sets-carry-bits

/// The lines drawn through or under text.
///
///     Text("$40").textDecorations(.strikethrough)
public struct TextDecorations: OptionSet, Sendable, Hashable {
    /// The flag bits.
    public let rawValue: Int32

    /// From the raw bits. `.underline`, `.strikethrough` and both together are
    /// the ordinary way in.
    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }

    /// Plain text.
    public static let none = TextDecorations([])

    /// A line under the text.
    public static let underline = TextDecorations(rawValue: 1 << 0)

    /// A line through it.
    public static let strikethrough = TextDecorations(rawValue: 1 << 1)
}

extension TextDecorations: HostRepresentable {}
