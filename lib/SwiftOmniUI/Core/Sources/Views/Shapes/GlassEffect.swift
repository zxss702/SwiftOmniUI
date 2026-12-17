//
//  GlassEffect.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/16.
//

// Fluent control-surface glass styling for arbitrary shapes:
// WinUI 3's ControlFillColor* translucent surface with its 1px vertical
// ControlElevationBorderBrush bevel, adapting to light and dark color schemes
// and optional tint / press interaction.

/// A surface style applied to a view within a shape via `View.glassEffect(_:in:)`.
///
/// On Windows / WinUI this renders the native Fluent button control surface
/// (`ControlFillColorDefault` rest fill, `ControlFillColorTertiary` pressed fill
/// when interactive, paired with the 1px vertical `ControlElevationBorderBrush`
/// bevel) clipped to any `Shape`.
public struct Glass: Equatable, Sendable {
    enum Variant: Equatable, Sendable {
        case regular
        case clear
        case identity
    }

    let variant: Variant
    let tintColor: Color?
    let isInteractive: Bool

    /// The standard translucent control surface.
    public static var regular: Glass {
        Glass(variant: .regular, tintColor: nil, isInteractive: false)
    }

    /// A lighter, more translucent control surface.
    public static var clear: Glass {
        Glass(variant: .clear, tintColor: nil, isInteractive: false)
    }

    /// No glass surface; leaves the view unchanged.
    public static var identity: Glass {
        Glass(variant: .identity, tintColor: nil, isInteractive: false)
    }

    /// Returns a copy of this glass style tinted with `color`.
    public func tint(_ color: Color?) -> Glass {
        Glass(variant: variant, tintColor: color, isInteractive: isInteractive)
    }

    /// Returns a copy of this glass style that responds to press interaction.
    public func interactive(_ isEnabled: Bool = true) -> Glass {
        Glass(variant: variant, tintColor: tintColor, isInteractive: isEnabled)
    }
}

extension Glass {
    // Opaque WinUI 3 Fluent control surface tokens (Light / Dark), matching
    // ControlSolidFillColorDefault / ControlFillColorDefault over Mica base so
    // scrolling content behind floating controls never bleeds through:
    //   Light: #FFFFFFFF (rest) / #FFF5F5F5 (pressed)
    //   Dark:  #FF2D2D2D (rest) / #FF272727 (pressed)
    static let regularRestFill = Color(light: Color("#FFFFFFFF"), dark: Color("#FF2D2D2D"))
    static let regularPressedFill = Color(light: Color("#FFF5F5F5"), dark: Color("#FF272727"))

    static let clearRestFill = Color(light: Color("#FFF9F9F9"), dark: Color("#FF272727"))
    static let clearPressedFill = Color(light: Color("#FFF0F0F0"), dark: Color("#FF232323"))

    // WinUI 3 ControlElevationBorderBrush:
    //   Light: #0F000000 top/body -> #29000000 bottom 1px shadow bevel
    //   Dark:  #18FFFFFF top 1px highlight -> #12FFFFFF body/bottom
    static let elevationBorderBrush: Brush = .linearGradient(
        [
            GradientStop(Color(light: Color("#0F000000"), dark: Color("#18FFFFFF")), 0.0),
            GradientStop(Color(light: Color("#0F000000"), dark: Color("#12FFFFFF")), 0.08),
            GradientStop(Color(light: Color("#0F000000"), dark: Color("#12FFFFFF")), 0.90),
            GradientStop(Color(light: Color("#29000000"), dark: Color("#12FFFFFF")), 1.0),
        ],
        startPoint: Point(0, 0),
        endPoint: Point(0, 1)
    )

    // WinUI 3 ControlStrokeColorDefaultBrush (flat border while pressed).
    static let pressedBorderBrush: Brush = .solidColor(
        Color(light: Color("#0F000000"), dark: Color("#12FFFFFF"))
    )

    var effectiveTint: Color? {
        guard let tintColor else { return nil }
        let hasLight = tintColor.light.alpha > 0
        let hasDark = (tintColor.dark?.alpha ?? tintColor.light.alpha) > 0
        return (hasLight || hasDark) ? tintColor : nil
    }

    func fillBrush(pressed: Bool) -> Brush {
        let base: Color = switch variant {
        case .regular:
            pressed ? Self.regularPressedFill : Self.regularRestFill
        case .clear:
            pressed ? Self.clearPressedFill : Self.clearRestFill
        case .identity:
            .clear
        }
        guard let tint = effectiveTint else {
            return .solidColor(base)
        }
        let activeTint = pressed ? tint.opacity(0.75) : tint
        return .solidColor(Self.composite(activeTint, over: base))
    }

    private static func composite(_ src: Color, over dst: Color) -> Color {
        let light = blend(src.light, over: dst.light)
        let dark = blend(src.dark ?? src.light, over: dst.dark ?? dst.light)
        return Color(light, dark: dark)
    }

    private static func blend(_ src: Color.Rgba, over dst: Color.Rgba) -> Color.Rgba {
        let sa = Double(src.alpha) / 255.0
        if sa >= 1.0 { return src }
        if sa <= 0.0 { return dst }
        let da = Double(dst.alpha) / 255.0
        let outA = sa + da * (1.0 - sa)
        guard outA > 0 else { return Color.Rgba(red: 0, green: 0, blue: 0, alpha: 0) }
        func channel(_ s: UInt8, _ d: UInt8) -> UInt8 {
            let value = (Double(s) * sa + Double(d) * da * (1.0 - sa)) / outA
            return UInt8(min(255, max(0, value.rounded())))
        }
        return Color.Rgba(
            red: channel(src.red, dst.red),
            green: channel(src.green, dst.green),
            blue: channel(src.blue, dst.blue),
            alpha: UInt8(min(255, max(0, (outA * 255.0).rounded())))
        )
    }

    func borderBrush(pressed: Bool) -> Brush {
        pressed ? Self.pressedBorderBrush : Self.elevationBorderBrush
    }
}

/// Groups views styled with `.glassEffect(_:in:)`.
public struct GlassEffectContainer<Content: View>: View {
    public let spacing: Double?
    let content: Content

    public init(spacing: Double? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        content
    }
}

extension View {
    /// Applies a Fluent control-surface glass style within `shape`.
    public func glassEffect(
        _ glass: Glass = .regular,
        in shape: some Shape = Capsule()
    ) -> some View {
        GlassEffectView(content: self, glass: glass, shape: shape)
    }
}

private struct GlassEffectView<Content: View, S: Shape>: View {
    let content: Content
    let glass: Glass
    let shape: S
    @State private var isPressed = false

    var body: some View {
        if glass.variant == .identity {
            content
        } else if glass.isInteractive {
            content
                .background {
                    GlassSurfaceBackground(glass: glass, shape: shape, isPressed: isPressed)
                }
                .hearing(ViewContract.pointerPressed) { _ in
                    isPressed = true
                }
                .hearing(ViewContract.pointerReleased) { _ in
                    isPressed = false
                }
                .hearing(ViewContract.pointerExited) {
                    isPressed = false
                }
        } else {
            content
                .background {
                    GlassSurfaceBackground(glass: glass, shape: shape, isPressed: false)
                }
        }
    }
}

private struct GlassSurfaceBackground<S: Shape>: View {
    let glass: Glass
    let shape: S
    let isPressed: Bool

    var body: some View {
        OutlinedGlassShape(
            shape: shape,
            fill: glass.fillBrush(pressed: isPressed),
            stroke: glass.borderBrush(pressed: isPressed),
            strokeWidth: 1
        )
    }
}

private struct OutlinedGlassShape<S: Shape>: View {
    let shape: S
    let fill: Brush
    let stroke: Brush?
    let strokeWidth: Double

    var node: Node {
        if let fixed = shape as? any PrimitiveShape {
            var node = switch fixed.outline {
            case .rectangle: Rectangle().node
            case .roundedRectangle(let radius): RoundedRectangle(cornerRadius: radius).node
            case .unevenRoundedRectangle(let cornerRadius):
                switch cornerRadius {
                case .uniform(let radius): RoundedRectangle(cornerRadius: radius).node
                case .corners(let topLeft, let topRight, let bottomLeft, let bottomRight):
                    UnevenRoundedRectangle(
                        topLeadingRadius: topLeft, bottomLeadingRadius: bottomLeft,
                        bottomTrailingRadius: bottomRight, topTrailingRadius: topRight,
                        style: .continuous).node
                }
            case .ellipse: Ellipse().node
            case .capsule: Capsule().node
            case .circle: Circle().node
            }
            node.props[ShapeContract.fill.token] = fill.propValue
            if let stroke, strokeWidth > 0 {
                node.props[ShapeContract.stroke.token] = stroke.propValue
                node.props[ShapeContract.strokeWidth.token] = .number(strokeWidth)
            }
            return node
        } else {
            return shape.revised { node in
                node.write(ShapeContract.fill, fill)
                if let stroke, strokeWidth > 0 {
                    node.write(ShapeContract.stroke, stroke)
                    node.write(ShapeContract.strokeWidth, strokeWidth)
                }
            }.node
        }
    }
}

