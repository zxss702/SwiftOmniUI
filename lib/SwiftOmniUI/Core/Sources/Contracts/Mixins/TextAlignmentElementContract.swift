//
//  TextAlignmentElementContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// Where text sits inside the space its own element was given.
public enum TextAlignmentElementContract: Contract {
    /// The tier's name.
    public static let name = "TextAlignmentElement"

    /// Aligned text is drawn.
    public static let tiers: [any Contract.Type] = [VisualElementContract.self]

    /// Where the text sits across its element.
    public static let multilineTextAlignment = ElementProperty<Self, TextAlignment>(
        "multilineTextAlignment", layer: .native)

    /// Where the text sits down its element.
    public static let verticalTextAlignment = ElementProperty<Self, TextAlignment>(
        "verticalTextAlignment", layer: .native)

    /// The tier's own members.
    public static let members: [any ContractMember] = [multilineTextAlignment, verticalTextAlignment]
}
