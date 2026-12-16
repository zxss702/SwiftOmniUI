//
//  BorderElement.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/16.
//

/// What an element draws of its own box - a layout's, a scroller's, a
/// button's: the shape its background fills, and an outline on it.
///
///     Button("Save")
///         .stroke(.cornflowerBlue)
///         .strokeWidth(1)
///         .shape(.roundedRectangle(8))
@preconcurrency @MainActor public protocol BorderElement: PropertyContainer {}

extension BorderElement {
    /// The shape the background and the outline follow, and - with `clipsContent` - what the element holds.
    package func shape(_ value: ContainerShape) -> Modified {
        setValue(BorderElementContract.shape, value)
    }

    /// What the outline is painted with; nothing is outlined without one.
    package func stroke(_ value: Brush) -> Modified {
        setValue(BorderElementContract.stroke, value)
    }

    /// The outline in one colour.
    package func stroke(_ value: Color) -> Modified {
        stroke(.solidColor(value))
    }

    /// The same, `width` wide - colour and thickness said together.
    package func stroke(_ value: Brush, width: Double) -> Modified {
        modified {
            $0.props[BorderElementContract.stroke.token] = value.propValue
            $0.write(BorderElementContract.strokeWidth, width)
        }
    }

    /// The same, in one colour.
    package func stroke(_ value: Color, width: Double) -> Modified {
        stroke(.solidColor(value), width: width)
    }

    /// How wide the outline is, in device units; one where none is said.
    package func strokeWidth(_ value: Double) -> Modified {
        setValue(BorderElementContract.strokeWidth, value)
    }
}

