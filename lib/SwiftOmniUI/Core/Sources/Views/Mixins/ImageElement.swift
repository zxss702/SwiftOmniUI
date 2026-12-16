//
//  ImageElement.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/7.
//

/// How `Image` and `Button` fit their picture. The picture itself goes in
/// their initializer, or in a button's `.icon(_:)`.
@preconcurrency @MainActor public protocol ImageElement: PropertyContainer {}

extension ImageElement {
    /// How the picture fills the space - the choice between showing all of it
    /// and filling every corner.
    ///
    /// `.fit` shows the whole picture and leaves empty room on two sides;
    /// `.fill` fills the room and crops what will not fit. `.stretch`
    /// stretches, which distorts, and `.center` draws the picture at its own
    /// size in the middle, scaling nothing.
    package func aspect(_ value: ContentMode) -> Modified {
        setValue(ImageElementContract.aspect, value)
    }

}

