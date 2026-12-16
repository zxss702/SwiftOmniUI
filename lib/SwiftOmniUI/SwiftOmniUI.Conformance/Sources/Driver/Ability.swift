//
//  Ability.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/27.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

/// An ability as a driver names it, taken apart: "tap on Text" is the act "tap" done on a Text; a read or a fact -
/// "read isOn of Switch" - has no element "on" it.
@_spi(Host) public struct Ability: Equatable, Sendable {
    /// The act, or the whole of a read.
    public let act: String

    /// The type of the element the act is done on; empty for a read.
    public let element: String

    /// `ability` taken apart.
    public init(_ ability: String) {
        var index = ability.startIndex
        while index < ability.endIndex {
            if ability[index...].hasPrefix(" on ") {
                act = String(ability[..<index])
                element = String(ability[ability.index(index, offsetBy: 4)...])
                return
            }
            index = ability.index(after: index)
        }
        act = ability
        element = ""
    }

    /// Whether it reads one of a view's transform's members: its translation, rotation, scale or pivot.
    public var readsATransform: Bool {
        Self.transforms.contains { act.hasPrefix("read \($0) of ") }
    }

    private static let transforms = [
        VisualElementContract.translationX.name, VisualElementContract.translationY.name,
        VisualElementContract.rotation.name, VisualElementContract.rotationX.name,
        VisualElementContract.rotationY.name, VisualElementContract.scale.name,
        VisualElementContract.scaleX.name, VisualElementContract.scaleY.name,
        VisualElementContract.pivotX.name, VisualElementContract.pivotY.name,
    ]
}
