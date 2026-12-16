//
//  PaddingElementContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// The space kept inside an element, around what it holds.
public enum PaddingElementContract: Contract {
    /// The tier's name.
    public static let name = "PaddingElement"

    /// Padding is kept inside a drawn element.
    public static let tiers: [any Contract.Type] = [VisualElementContract.self]

    /// The space inside the element, between its edges and what it holds.
    public static let contentPadding = ElementProperty<Self, EdgeInsets>("contentPadding", layer: .native, moves: .spacing)

    /// The tier's own members.
    public static let members: [any ContractMember] = [contentPadding]
}
