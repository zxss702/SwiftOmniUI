// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

/// `PositionIndicator`'s own properties, shared by the control and its
/// `Style<PositionIndicator>`.
public protocol PositionIndicatorProperties: PropertyContainer {}

extension PositionIndicatorProperties {
    /// How many dots there are.
    ///
    /// The other way to say it is `PositionIndicator(items) { … }`, which counts
    /// its items itself - one or the other, never both.
    internal func count(_ value: Int) -> Modified {
        setValue(PositionIndicatorContract.count, value)
    }

    /// Which dot is the current one, counting from 0 - usually the state a
    /// gallery's `position($shown)` writes.
    public func position(_ value: Int) -> Modified {
        setValue(PositionIndicatorContract.position, value)
    }

}

/// The row of dots under a run of cards, saying how many there are and which
/// one is showing.
///
///     PositionIndicator()
///         .count(cards.count)
///         .position(shown)
///         .indicatorColor(.lightGray)
///         .selectedIndicatorColor(.cornflowerBlue)
///
/// It is joined to a `GalleryView` by shared state: the gallery's
/// `.position($shown)` writes it as the user swipes, and `.position(shown)`
/// here reads it. It serves anything with a place in a sequence.
public struct PositionIndicator: VisualElement, PositionIndicatorProperties{
    /// The node this control describes.
    public var node: Node

    /// An empty one - what a `Style<PositionIndicator>` is written against.
    internal init() {
        node = Node(contract: PositionIndicatorContract.self)
    }

    /// Each dot is described as a view of its own and built from the supplied
    /// content closure.
    ///
    ///     PositionIndicator(cards) { _ in
    ///         Image("diamond.png")
    ///     }
    ///     .position(shown)
    ///
    /// The items take the place of `count`, which is derived from them.
    public init<Items: RandomAccessCollection>(
        _ items: Items,
        content: (Items.Element) -> any View
    ) {
        node = Node(contract: PositionIndicatorContract.self, children: items.map { content($0).node })
    }

}

