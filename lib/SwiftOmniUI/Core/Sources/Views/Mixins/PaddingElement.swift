//
//  PaddingElement.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/25.
//  Update by 知阳 on 2026/12/16.
//

/// The space a control keeps inside itself, around its content: worn by
/// every layout, and by the controls that pad their content - Text, Button
/// and ScrollView among them.
@preconcurrency @MainActor public protocol PaddingElement: VisualElement {}

extension PaddingElement {
    /// The space kept inside the view, between its edge and its content.
    /// Margin is the space outside.
    ///
    ///     VStack { … }.contentPadding(24)
    package func contentPadding(_ value: EdgeInsets) -> Modified { setValue(PaddingElementContract.contentPadding, value) }

    /// Left and right, then top and bottom.
    package func contentPadding(_ horizontalSize: Double, _ verticalSize: Double) -> Modified {
        contentPadding(EdgeInsets(horizontalSize, verticalSize))
    }

    /// Each side in turn: left, top, right, bottom.
    package func contentPadding(_ left: Double, _ top: Double, _ right: Double, _ bottom: Double) -> Modified {
        contentPadding(EdgeInsets(left, top, right, bottom))
    }
}

