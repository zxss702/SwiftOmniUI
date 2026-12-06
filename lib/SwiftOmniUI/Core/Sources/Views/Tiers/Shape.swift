// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

/// The properties every shape has, shared by the control and its `Style`.
public protocol ShapeProperties: ViewProperties {}

/// A drawn outline.
@preconcurrency @MainActor public protocol Shape: View {
    /// The outline in the view's allocated local rectangle.
    func path(in rect: Rect) -> Path
}

extension Shape {
    public var node: Node {
        Node.composed(self, type: ElementTypeNames.qualified(Self.self)) {
            var node = Node(shape: PathContract.self)
            node.shapePath = { size in self.path(in: Rect(0, 0, size.width, size.height)).geometry.arcsAsCubics.flatMap(\.numbers) }
            return node
        }
    }

    @_disfavoredOverload public func fill(_ value: Brush) -> ModifiedContent { revised { $0.write(ShapeContract.fill, value) } }
    @_disfavoredOverload public func fill(_ value: Color) -> ModifiedContent { fill(value.brush) }
    @_disfavoredOverload public func fill(_ style: some ShapeStyle) -> ModifiedContent { fill(style.brush) }
    @_disfavoredOverload public func fill(_ style: some ShapeStyle, style fillStyle: FillStyle) -> ModifiedContent {
        fill(style.brush).setValue(ShapeContract.fillRule, fillStyle.isEOFilled ? .evenOdd : .nonzero)
    }
    @_disfavoredOverload internal func aspect(_ value: ContentMode) -> ModifiedContent {
        revised { $0.write(ShapeContract.aspect, value) }
    }
    @_disfavoredOverload public func stroke(_ value: Brush) -> ModifiedContent { revised { $0.write(ShapeContract.stroke, value) } }
    @_disfavoredOverload public func stroke(_ value: Color) -> ModifiedContent { stroke(value.brush) }
    @_disfavoredOverload public func stroke(_ style: some ShapeStyle) -> ModifiedContent { stroke(style.brush) }
    @_disfavoredOverload public func stroke(_ style: some ShapeStyle, lineWidth: Double) -> ModifiedContent {
        stroke(style.brush).setValue(ShapeContract.strokeWidth, lineWidth)
    }
    @_disfavoredOverload public func stroke(_ style: some ShapeStyle, style strokeStyle: StrokeStyle) -> ModifiedContent {
        revised { $0.applyStrokeStyle(style.brush, strokeStyle) }
    }
    @_disfavoredOverload public func stroke(lineWidth: Double = 1) -> ModifiedContent {
        revised {
            $0.strokeUsesForeground = true
            $0.write(ShapeContract.strokeWidth, lineWidth)
        }
    }
    @_disfavoredOverload public func stroke(style strokeStyle: StrokeStyle) -> ModifiedContent {
        revised {
            $0.strokeUsesForeground = true
            $0.applyStrokeStyle(nil, strokeStyle)
        }
    }
}

extension ShapeProperties {

    /// What the inside of the shape is painted with.
    ///
    ///     Ellipse().fill(.linearGradient([GradientStop(.gold, 0), GradientStop(.tomato, 1)]))
    public func fill(_ value: Brush) -> Modified { setValue(ShapeContract.fill, value) }

    /// The same, in one colour - `.fill(.solidColor(colour))` said shortly.
    public func fill(_ value: Color) -> Modified { fill(.solidColor(value)) }

    /// The same, said as a style - a colour, a gradient or a material.
    ///
    ///     Capsule().fill(LinearGradient(colors: [.mint, .teal],
    ///         startPoint: .top, endPoint: .bottom))
    ///     shape.fill(.ultraThinMaterial)
    public func fill(_ style: some ShapeStyle) -> Modified { fill(style.brush) }

    public func fill(_ style: some ShapeStyle, style fillStyle: FillStyle) -> Modified {
        modified {
            $0.write(ShapeContract.fill, style.brush)
            $0.write(ShapeContract.fillRule, fillStyle.isEOFilled ? .evenOdd : .nonzero)
        }
    }

    /// What the outline is painted with.
    public func stroke(_ value: Brush) -> Modified { setValue(ShapeContract.stroke, value) }

    /// The same, in one colour.
    public func stroke(_ value: Color) -> Modified { stroke(.solidColor(value)) }

    /// The same, said as a style.
    public func stroke(_ style: some ShapeStyle) -> Modified { stroke(style.brush) }

    /// `style` stroked `lineWidth` wide - the SwiftUI spelling of
    /// `stroke(_:)` with its thickness said alongside.
    public func stroke(_ style: some ShapeStyle, lineWidth: Double) -> Modified {
        modified {
            $0.write(ShapeContract.stroke, style.brush)
            $0.write(ShapeContract.strokeWidth, lineWidth)
        }
    }

    /// `style` stroked as `strokeStyle` says - the SwiftUI spelling carrying
    /// width, cap, join, miter and dashes together.
    public func stroke(_ style: some ShapeStyle, style strokeStyle: StrokeStyle) -> Modified {
        modified { $0.applyStrokeStyle(style.brush, strokeStyle) }
    }

    /// Outlines this shape with the inherited foreground style (or `.primary`)
    /// at `lineWidth`.
    public func stroke(lineWidth: Double = 1) -> Modified {
        modified {
            $0.strokeUsesForeground = true
            $0.write(ShapeContract.strokeWidth, lineWidth)
        }
    }

    /// Outlines this shape with the inherited foreground style (or `.primary`)
    /// using `strokeStyle`.
    public func stroke(style strokeStyle: StrokeStyle) -> Modified {
        modified {
            $0.strokeUsesForeground = true
            $0.applyStrokeStyle(nil, strokeStyle)
        }
    }

    /// How thick the outline is, in device units - 1 unless said. A thickness
    /// with no `.stroke` draws nothing.
    internal func strokeWidth(_ value: Double) -> Modified {
        setValue(ShapeContract.strokeWidth, value)
    }

    /// How the ends of an open line are drawn.
    internal func strokeLineCap(_ value: LineCap) -> Modified {
        setValue(ShapeContract.strokeLineCap, value)
    }

    /// What the shape does with the room it is given - the `ContentMode` an Image
    /// takes too. `.fit`, the default, scales the drawing to fit and keeps its
    /// proportions; `.center` keeps the size its own numbers say. A Path retains
    /// local coordinates until an aspect is explicitly set.
    internal func aspect(_ value: ContentMode) -> Modified { setValue(ShapeContract.aspect, value) }
}

extension ShapeProperties {
    /// The outline painted inside the shape's own bounds - where `.stroke`
    /// would straddle them by half its width.
    ///
    ///     RoundedRectangle(cornerRadius: 24)
    ///         .strokeBorder(.accent, lineWidth: 2)
    public func strokeBorder(_ value: Brush, lineWidth: Double = 1) -> Modified {
        modified {
            $0.write(ShapeContract.strokeBorder, value)
            $0.write(ShapeContract.strokeWidth, lineWidth)
        }
    }

    /// The same, in one colour.
    public func strokeBorder(_ value: Color, lineWidth: Double = 1) -> Modified {
        strokeBorder(.solidColor(value), lineWidth: lineWidth)
    }

    /// Outlines inside the shape's bounds with the inherited foreground style
    /// (or `.primary`) at `lineWidth`.
    public func strokeBorder(lineWidth: Double = 1) -> Modified {
        modified {
            $0.strokeBorderUsesForeground = true
            $0.write(ShapeContract.strokeWidth, lineWidth)
        }
    }
}

// Shape view modifiers and native shape properties write exactly the same
// members. ModifiedContent keeps its existing layout/image tiers, avoiding
// conflicting stroke/aspect overloads for every other modified view.
extension Node {
    fileprivate mutating func applyStrokeStyle(_ brush: Brush?, _ style: StrokeStyle) {
        if let brush { write(ShapeContract.stroke, brush) }
        write(ShapeContract.strokeWidth, style.lineWidth)
        write(ShapeContract.strokeLineCap, style.lineCap)
        write(ShapeContract.strokeLineJoin, style.lineJoin)
        write(ShapeContract.strokeMiterLimit, style.miterLimit)
        write(ShapeContract.strokeDashPattern, style.dash)
        write(ShapeContract.strokeDashOffset, style.dashPhase)
        write(ShapeContract.strokeDashInPathUnits, true)
        write(ShapeContract.strokePhaseInPathUnits, true)
    }
}
