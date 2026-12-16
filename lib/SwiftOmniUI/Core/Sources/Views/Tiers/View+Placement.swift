//
//  View+Placement.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// Where a view sits in a Grid or a ZStack, written on the view. The property
// half lives on `ViewProperties`, which a `Style` targeting a view also
// carries; the `@_disfavoredOverload` twins on `View` answer a composed view.
// Design: docs/design/views/modifiers.md#placement-is-written-on-the-child

extension VisualElement {
    /// Which row of the enclosing Grid the view sits in, counting from 0.
    ///
    ///     Text("Name").gridRow(0).gridColumn(0)
    ///     TextField($name).gridRow(0).gridColumn(1)
    package func gridRow(_ value: Int) -> Modified { setValue(ViewContract.gridRow, value) }

    /// Which column of the enclosing Grid the view sits in, counting from 0.
    @_spi(Host) public func gridColumn(_ value: Int) -> Modified { setValue(ViewContract.gridColumn, value) }

    /// The part of the enclosing ZStack's room the view stands in, in device
    /// units or in fractions of the room; the whole room without it.
    ///
    ///     Text("Right half").area(.proportional(0.5, 0, 0.5, 1))
    package func area(_ value: Area) -> Modified { setValue(ViewContract.area, value) }
}

extension View {
    /// Which row of the enclosing Grid the view sits in, counting from 0.
    ///
    ///     Text("Name").gridRow(0).gridColumn(0)
    ///     TextField($name).gridRow(0).gridColumn(1)
    @_disfavoredOverload
    package func gridRow(_ value: Int) -> ModifiedContent { setting(ViewContract.gridRow, value) }

    /// Which column of the enclosing Grid the view sits in, counting from 0.
    @_disfavoredOverload
    @_spi(Host) public func gridColumn(_ value: Int) -> ModifiedContent { setting(ViewContract.gridColumn, value) }

    /// The part of the enclosing ZStack's room the view stands in, in device
    /// units or in fractions of the room; the whole room without it.
    ///
    ///     Text("Right half").area(.proportional(0.5, 0, 0.5, 1))
    @_disfavoredOverload
    package func area(_ value: Area) -> ModifiedContent { setting(ViewContract.area, value) }
}

extension View {

    /// Where the grid cell holding this view aligns it across the column -
    /// the cell's say, which is what a column of like-aligned cells comes to:
    ///
    ///     cellContent()
    ///         .gridColumnAlignment(.trailing)
    ///
    /// The SwiftUI spelling of SwiftOmniUI's `horizontalAlignment` on a grid
    /// child.
    public func gridColumnAlignment(_ alignment: HorizontalAlignment) -> ModifiedContent {
        setting(ViewContract.horizontalAlignment, alignment.axis)
    }

    /// How many columns this grid cell covers, counting from its own -
    /// SwiftUI's `.gridCellColumns(2)`.
    public func gridCellColumns(_ count: Int) -> ModifiedContent {
        setting(ViewContract.gridColumnSpan, count)
    }
}
