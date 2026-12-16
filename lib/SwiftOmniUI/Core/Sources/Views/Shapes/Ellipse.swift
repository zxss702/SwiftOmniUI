//
//  Ellipse.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/16.
//

/// An oval filling the room it is given - a circle when that room is square.
///
///     Ellipse()
///         .fill(.tomato)
///         .frame(width: 48)
///         .frame(height: 48)
///
/// An outline needs a `.stroke`, 1 unit wide unless `.strokeWidth` says
/// otherwise.
///
/// A round avatar or a status dot is this control sized square. For a rounded
/// RECTANGLE, use a `Rectangle` with a `cornerRadius`, or a layout with a
/// `.shape`.
public struct Ellipse: Shape, VisualElement {
    /// The node this control describes.
    public var node: Node

    /// An ellipse - which is also what a `Style<Ellipse>` is written against.
    public init() {
        node = Node(shape: EllipseContract.self)
    }
}
