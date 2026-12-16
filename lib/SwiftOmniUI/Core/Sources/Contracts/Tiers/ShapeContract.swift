//
//  ShapeContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// What every drawn shape has: what fills it, the line around it, how it fits
/// its room, and a transform of its own drawing.
public enum ShapeContract: Contract {
    /// The tier's name.
    public static let name = "Shape"

    /// A shape is a view.
    public static let tiers: [any Contract.Type] = [ViewContract.self]

    /// How the shape fills the room it was given when the two differ.
    public static let aspect = ElementProperty<Self, ContentMode>("aspect", layer: .native)

    /// What the inside of the shape is painted with.
    public static let fill = ElementProperty<Self, Brush>("fill", layer: .stateUI)

    public static let fillRule = ElementProperty<Self, FillRule>("fillRule", layer: .stateUI)

    /// Public StrokeStyle uses path units; the older SPI setters use widths.
    public static let strokeDashInPathUnits = ElementProperty<Self, Bool>("strokeDashInPathUnits", layer: .stateUI)

    public static let strokePhaseInPathUnits = ElementProperty<Self, Bool>("strokePhaseInPathUnits", layer: .stateUI)

    /// A transform of the shape's drawing, which moves nothing around it.
    public static let renderTransform = ElementProperty<Self, ViewTransform>("renderTransform", layer: .native)

    /// What the outline is painted with.
    public static let stroke = ElementProperty<Self, Brush>("stroke", layer: .stateUI)

    /// The outline drawn inside the shape's own bounds - `.strokeBorder`
    /// writes it where `.stroke` would straddle them.
    public static let strokeBorder = ElementProperty<Self, Brush>("strokeBorder", layer: .stateUI)

    /// How far into the dash pattern the outline starts.
    public static let strokeDashOffset = ElementProperty<Self, Double>("strokeDashOffset", layer: .stateUI)

    /// The outline's dashes and gaps, in turn, in stroke widths.
    public static let strokeDashPattern = ElementProperty<Self, [Double]>(
        "strokeDashPattern", layer: .stateUI, travels: false)

    /// How the ends of an open outline are drawn.
    public static let strokeLineCap = ElementProperty<Self, LineCap>("strokeLineCap", layer: .stateUI)

    /// How two segments of the outline meet.
    public static let strokeLineJoin = ElementProperty<Self, LineJoin>("strokeLineJoin", layer: .stateUI)

    /// How far out a sharp corner may reach before it is cut off.
    public static let strokeMiterLimit = ElementProperty<Self, Double>("strokeMiterLimit", layer: .stateUI)

    /// How thick the outline is.
    public static let strokeWidth = ElementProperty<Self, Double>(
        "strokeWidth", layer: .stateUI, moves: .size)

    /// The tier's own members.
    public static let members: [any ContractMember] = [
        aspect, fill, renderTransform, stroke, strokeBorder, strokeDashOffset, strokeDashPattern,
        strokeLineCap, strokeLineJoin, strokeMiterLimit, strokeWidth, fillRule, strokeDashInPathUnits, strokePhaseInPathUnits,
    ]
}
