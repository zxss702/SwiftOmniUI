//
//  ImageElementContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// How a picture fills the room it was given.
public enum ImageElementContract: Contract {
    /// The tier's name.
    public static let name = "ImageElement"

    /// A picture's fit is carried as a value in the tree.
    public static let tiers: [any Contract.Type] = [PropertyContainerContract.self]

    /// How the picture fills its room when the two are not the same shape.
    public static let aspect = ElementProperty<Self, ContentMode>("aspect", layer: .native)

    /// The tier's own members.
    public static let members: [any ContractMember] = [aspect]
}
