//
//  DecorableTextElementContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// The lines drawn through or under text.
public enum DecorableTextElementContract: Contract {
    /// The tier's name.
    public static let name = "DecorableTextElement"

    /// Decorations are carried as a value in the tree.
    public static let tiers: [any Contract.Type] = [PropertyContainerContract.self]

    /// Whether the text is underlined, struck through, or both.
    public static let textDecorations = ElementProperty<Self, TextDecorations>("textDecorations", layer: .native)

    /// The tier's own members.
    public static let members: [any ContractMember] = [textDecorations]
}
