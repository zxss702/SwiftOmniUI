//
//  Prop.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/11/7.
//

/// One semantic property of a control, with the same spelling the matching
/// modifier writes.
///
/// Comparable by name because a message writes a node's properties in name
/// order - that is what makes two renders of the same tree byte-identical.
public struct Prop: Hashable, Comparable, Sendable, ExpressibleByStringLiteral,
    CustomStringConvertible {
    /// The property's stable SwiftOmniUI name.
    public var name: String { key.name }

    private let key: KeyName

    /// A property key from its name - what a member's token is made from.
    public init(_ name: String) {
        self.key = KeyName(name)
    }

    /// The literal form, so a name reads plainly where a key is compared:
    /// `property == "fontSize"`.
    public init(stringLiteral value: String) {
        self.init(value)
    }

    /// The name, so an interpolated diagnostic prints it plainly.
    public var description: String { name }

    /// Name order - the order a message writes properties in.
    public static func < (lhs: Prop, rhs: Prop) -> Bool {
        lhs.key < rhs.key
    }
}
