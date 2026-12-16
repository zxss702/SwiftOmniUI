//
//  TextAlignmentElement.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/25.
//  Update by 知阳 on 2026/12/16.
//

/// Where a control's text sits inside the control - not where the control
/// sits in its parent, which is `horizontalAlignment` and `verticalAlignment`.
@preconcurrency @MainActor public protocol TextAlignmentElement: VisualElement {}

extension TextAlignmentElement {
    /// Where the text sits within the control's own width.
    public func multilineTextAlignment(_ value: TextAlignment) -> Modified {
        setValue(TextAlignmentElementContract.multilineTextAlignment, value)
    }

}

