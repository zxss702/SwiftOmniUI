//
//  Prop.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/17.
//

/// Dense 1-byte tag embedded directly on `Prop` for O(1) jump-table dispatch in
/// `SlotArena`, `MountedElement`, and native hosts — zero dictionary/hash lookups.
@_spi(Host) public enum CompactPropTag: UInt8, Sendable {
    case extra = 0
    // Layout (1..32)
    case width, height, minWidth, maxWidth, minHeight, maxHeight
    case spacing, flex, layoutPriority, padding, contentPadding
    case hAlign, vAlign, hAlignDefault, vAlignDefault
    case gridRow, gridColumn, gridRowSpan, gridColumnSpan
    case zIndex, layoutDirection, orientation
    case isFrameContent, isLayoutDecoration, aspectFit
    case isResizable, imageAspect, hGuide, vGuide, area, itemsLayout, isGeometryReader
    // Visual (33..48)
    case opacity, blur, blendMode, isVisible, isEnabled
    case ignoresInput, clipsContent, allowDrop, pointerStyle
    case background, foregroundStyle, fill, stroke, strokeWidth, cornerRadius, shape
    // Transform (49..58)
    case translationX, translationY, rotation, rotationX, rotationY
    case scale, scaleX, scaleY, pivotX, pivotY
    // Text (59..76)
    case text, fontSize, fontWeight, fontDesign, fontAttributes, fontFamily
    case lineLimit, multilineTextAlignment, verticalTextAlignment, lineBreak
    case lineSpacing, lineHeight, characterSpacing, selectable, reportsLayout
    case textCase, textDecorations, minimumScaleFactor
}

/// Precomputed 1-byte metadata flags embedded directly on `Prop` at token creation time.
@_spi(Host) public struct CompactPropFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let measured            = CompactPropFlags(rawValue: 1 << 0)
    public static let arranged            = CompactPropFlags(rawValue: 1 << 1)
    public static let chrome              = CompactPropFlags(rawValue: 1 << 2)
    public static let direction           = CompactPropFlags(rawValue: 1 << 3)
    public static let layoutInput         = CompactPropFlags(rawValue: 1 << 4)
    public static let flatteningSensitive = CompactPropFlags(rawValue: 1 << 5)
    public static let pureFrameLayout     = CompactPropFlags(rawValue: 1 << 6)
}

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
