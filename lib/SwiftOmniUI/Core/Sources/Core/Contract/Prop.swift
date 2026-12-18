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

    /// Stable FNV-1a 64-bit hash of the property name for O(1) dispatch tables.
    @_spi(Host) public var rawNumber: UInt64 { key.number }

    /// Precomputed 1-byte dense tag for zero-hash jump-table dispatch in `SlotArena` and hosts.
    @_spi(Host) public let compactTag: CompactPropTag

    /// Precomputed 1-byte classification flags (measured/arranged/chrome/layoutInput/flattening).
    @_spi(Host) public let compactFlags: CompactPropFlags

    private let key: KeyName

    /// A property key from its name - what a member's token is made from.
    public init(_ name: String) {
        self.key = KeyName(name)
        let (tag, flags) = Self.classify(name)
        self.compactTag = tag
        self.compactFlags = flags
    }

    /// The literal form, so a name reads plainly where a key is compared:
    /// `property == "fontSize"`.
    public init(stringLiteral value: String) {
        self.init(value)
    }

    /// The name, so an interpolated diagnostic prints it plainly.
    public var description: String { name }

    public static func == (lhs: Prop, rhs: Prop) -> Bool {
        lhs.key == rhs.key
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(key)
    }

    /// Name order - the order a message writes properties in.
    public static func < (lhs: Prop, rhs: Prop) -> Bool {
        lhs.key < rhs.key
    }

    /// One-time static classification executed when each `Prop` token is initialized.
    private static func classify(_ name: String) -> (CompactPropTag, CompactPropFlags) {
        let tag: CompactPropTag
        switch name {
        // Layout (1..32)
        case "width": tag = .width
        case "height": tag = .height
        case "minimumWidth": tag = .minWidth
        case "maximumWidth": tag = .maxWidth
        case "minimumHeight": tag = .minHeight
        case "maximumHeight": tag = .maxHeight
        case "spacing": tag = .spacing
        case "flex": tag = .flex
        case "layoutPriority": tag = .layoutPriority
        case "padding": tag = .padding
        case "contentPadding": tag = .contentPadding
        case "horizontalAlignment": tag = .hAlign
        case "verticalAlignment": tag = .vAlign
        case "horizontalAlignmentDefault": tag = .hAlignDefault
        case "verticalAlignmentDefault": tag = .vAlignDefault
        case "gridRow": tag = .gridRow
        case "gridColumn": tag = .gridColumn
        case "gridRowSpan": tag = .gridRowSpan
        case "gridColumnSpan": tag = .gridColumnSpan
        case "zIndex": tag = .zIndex
        case "layoutDirection": tag = .layoutDirection
        case "orientation": tag = .orientation
        case "isFrameContent": tag = .isFrameContent
        case "isLayoutDecoration": tag = .isLayoutDecoration
        case "aspectFit": tag = .aspectFit
        case "isResizable": tag = .isResizable
        case "aspect": tag = .imageAspect
        case "horizontalGuide": tag = .hGuide
        case "verticalGuide": tag = .vGuide
        case "area": tag = .area
        case "itemsLayout": tag = .itemsLayout
        case "isGeometryReader": tag = .isGeometryReader
        // Visual (33..48)
        case "opacity": tag = .opacity
        case "blur": tag = .blur
        case "blendMode": tag = .blendMode
        case "isVisible": tag = .isVisible
        case "isEnabled": tag = .isEnabled
        case "ignoresInput": tag = .ignoresInput
        case "clipsContent": tag = .clipsContent
        case "allowDrop": tag = .allowDrop
        case "pointerStyle": tag = .pointerStyle
        case "background": tag = .background
        case "foregroundStyle": tag = .foregroundStyle
        case "fill": tag = .fill
        case "stroke": tag = .stroke
        case "strokeWidth": tag = .strokeWidth
        case "cornerRadius": tag = .cornerRadius
        case "shape": tag = .shape
        // Transform (49..58)
        case "translationX": tag = .translationX
        case "translationY": tag = .translationY
        case "rotation": tag = .rotation
        case "rotationX": tag = .rotationX
        case "rotationY": tag = .rotationY
        case "scale": tag = .scale
        case "scaleX": tag = .scaleX
        case "scaleY": tag = .scaleY
        case "pivotX": tag = .pivotX
        case "pivotY": tag = .pivotY
        // Text (59..76)
        case "text": tag = .text
        case "fontSize": tag = .fontSize
        case "fontWeight": tag = .fontWeight
        case "fontDesign": tag = .fontDesign
        case "fontAttributes": tag = .fontAttributes
        case "fontFamily": tag = .fontFamily
        case "lineLimit": tag = .lineLimit
        case "multilineTextAlignment": tag = .multilineTextAlignment
        case "verticalTextAlignment": tag = .verticalTextAlignment
        case "lineBreak": tag = .lineBreak
        case "lineSpacing": tag = .lineSpacing
        case "lineHeight": tag = .lineHeight
        case "characterSpacing": tag = .characterSpacing
        case "selectable": tag = .selectable
        case "reportsLayout": tag = .reportsLayout
        case "textCase": tag = .textCase
        case "textDecorations": tag = .textDecorations
        case "minimumScaleFactor": tag = .minimumScaleFactor
        default: tag = .extra
        }

        var flags: CompactPropFlags = []

        // Unmeasured properties (everything else sets .measured)
        let isUnmeasured: Bool
        switch name {
        case "opacity", "blur", "background", "foregroundStyle", "placeholderColor", "tint", "color",
             "isEnabled", "isOn", "value", "minimum", "maximum", "progress", "cursorPosition",
             "selectionLength", "stroke", "fill", "strokeWidth", "strokeDashPattern", "strokeDashOffset",
             "strokeLineCap", "strokeLineJoin", "strokeMiterLimit", "shape", "cornerRadius",
             "renderTransform", "barBackgroundColor", "barForegroundColor", "drawable", "scrollOffset",
             "clipsContent", "ignoresInput", "letsInputThrough", "pointerStyle",
             "horizontalContentAlignment", "verticalContentAlignment",
             "translationX", "translationY", "rotation", "rotationX", "rotationY",
             "scale", "scaleX", "scaleY", "pivotX", "pivotY",
             "accessibilityChildBehavior", "accessibilityHeadingLevel", "accessibilityHint",
             "accessibilityIdentifier", "accessibilityLabel", "accessibilityTraits",
             "isAccessibilityHidden", "automationExcludedWithChildren":
            isUnmeasured = true
        default:
            isUnmeasured = false
        }
        if !isUnmeasured { flags.insert(.measured) }

        // Arranged properties
        switch name {
        case "padding", "horizontalAlignment", "verticalAlignment",
             "width", "height", "minimumWidth", "minimumHeight", "maximumWidth", "maximumHeight",
             "isVisible", "isGeometryReader", "safeAreaInsetEdge", "ignoresSafeArea", "safeAreaPadding",
             "gridRow", "gridColumn", "gridRowSpan", "gridColumnSpan", "area":
            flags.insert(.arranged)
            flags.insert(.layoutInput)
        case "backgroundExtendsSafeArea", "flex", "isFrameContent", "isLayoutDecoration", "orientation",
             "horizontalAlignmentDefault", "verticalAlignmentDefault", "layoutPriority",
             "horizontalGuide", "verticalGuide", "isResizable", "aspect", "aspectFit":
            flags.insert(.layoutInput)
        default:
            break
        }

        // Pure frame layout properties (WinUIElement Fast Path 3)
        switch name {
        case "width", "height", "minimumWidth", "maximumWidth", "minimumHeight", "maximumHeight",
             "padding", "horizontalAlignment", "verticalAlignment", "layoutPriority":
            flags.insert(.pureFrameLayout)
        default:
            break
        }

        // Chrome properties
        switch name {
        case "title", "titleKey", "subtitle", "subtitleKey", "document",
             "windowBackground", "toolbarVisibility", "toolbarBackground",
             "barBackgroundColor", "barForegroundColor", "backButtonTitle", "badge",
             "safeAreaInsetEdge", "hiddenSafeBarBackground", "isVisible", "clipsContent",
             "preferredColumnWidth", "presentationDetents", "interactiveDismissDisabled":
            flags.insert(.chrome)
        default:
            break
        }

        if name == "layoutDirection" {
            flags.insert(.direction)
        }

        // Flattening-sensitive properties (WinUIElement)
        switch name {
        case "translationX", "translationY", "rotationX", "rotationY", "scale", "blur",
             "transition", "clipPath", "hint", "pointerStyle",
             "accessibilityChildBehavior", "accessibilityHeadingLevel", "accessibilityHint",
             "accessibilityIdentifier", "accessibilityLabel", "accessibilityTraits",
             "isAccessibilityHidden", "automationExcludedWithChildren",
             "opacity", "scaleX", "scaleY", "rotation", "pivotX", "pivotY",
             "isVisible", "isEnabled", "allowDrop", "selectionActive", "blendMode",
             "safeAreaPadding", "safeAreaInsetEdge", "ignoresSafeArea",
             "textRenderer", "selectable", "renderTransform", "aspect",
             "fill", "stroke", "strokeWidth", "flex",
             "scrollHeader", "scrollRuler", "scrollBootstrap",
             "background", "clipsContent", "shape", "zIndex":
            flags.insert(.flatteningSensitive)
        default:
            break
        }

        return (tag, flags)
    }
}
