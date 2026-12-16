//
//  FontElementContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// The font text is drawn in: its family, its size, its weight and slant, and
/// whether it follows the user's text-size setting.
public enum FontElementContract: Contract {
    /// The tier's name.
    public static let name = "FontElement"

    /// A font is carried as values in the tree.
    public static let tiers: [any Contract.Type] = [PropertyContainerContract.self]

    /// Whether the text is bold, italic, or both.
    public static let fontAttributes = ElementProperty<Self, FontAttributes>("fontAttributes", layer: .native)

    /// Whether the text follows the user's text-size setting.
    public static let fontAutoScalingEnabled = ElementProperty<Self, Bool>(
        "fontAutoScalingEnabled", layer: .adaptive)

    /// The font family, by its name.
    public static let fontFamily = ElementProperty<Self, Name>("fontFamily", layer: .native)

    /// The font size, in device units.
    public static let fontSize = ElementProperty<Self, Double>("fontSize", layer: .native, moves: .text)

    /// One of the platform's named text styles - the size the platform
    /// chooses for it, following the user's text-size setting. Where it
    /// stands, `fontSize` is a floor to the style's size only where larger.
    public static let fontTextStyle = ElementProperty<Self, FontTextStyle>("fontTextStyle", layer: .native)

    /// The font's weight on the 100-900 scale - `Font.Weight`.
    public static let fontWeight = ElementProperty<Self, Font.Weight>("fontWeight", layer: .native)

    /// The letter shape of the system font.
    public static let fontDesign = ElementProperty<Self, FontDesign>("fontDesign", layer: .native)

    /// The tier's own members.
    public static let members: [any ContractMember] = [
        fontAttributes, fontAutoScalingEnabled, fontFamily, fontSize,
        fontTextStyle, fontWeight, fontDesign,
    ]
}
