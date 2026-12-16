//
//  TextStyleElementContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// How text looks wherever it is drawn: its colour and the space between its
/// letters.
public enum TextStyleElementContract: Contract {
    /// The tier's name.
    public static let name = "TextStyleElement"

    /// Text carries values in the tree.
    public static let tiers: [any Contract.Type] = [PropertyContainerContract.self]

    /// The space between the letters.
    public static let characterSpacing = ElementProperty<Self, Double>(
        "characterSpacing", layer: .native, moves: .text)

    /// The colour the text is drawn in.
    public static let foregroundStyle = ElementProperty<Self, Color>("foregroundStyle", layer: .native)

    /// The tier's own members.
    public static let members: [any ContractMember] = [characterSpacing, foregroundStyle]
}
