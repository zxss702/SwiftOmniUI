//
//  MountedElement+Measuring.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

/// Which of an element's properties its layouts read, the same on every host.
/// Design: docs/design/host/layout.md#measured-once
extension MountedElement {
    /// The properties a parent reads into its child's place: a change arranges the parent again.
    public static let arrangedProperties: Set<Prop> = [
        .padding, .horizontalAlignment, .verticalAlignment,
        .width, .height,
        .minimumWidth, .minimumHeight,
        .maximumWidth, .maximumHeight,
        .isVisible,
        .isGeometryReader, .safeAreaInsetEdge, .ignoresSafeArea, .safeAreaPadding,
        .gridRow, .gridColumn, .gridRowSpan, .gridColumnSpan,
        .area,
    ]

    /// The properties drawn without changing any measurement; any other one measures the element again.
    public static let unmeasuredProperties = Set<Prop>([
        .opacity, .blur, .background, .foregroundStyle, .placeholderColor, .tint, .color, .isEnabled,
        .isOn, .value, .minimum, .maximum, .progress, .cursorPosition, .selectionLength,
        .stroke, .fill, .strokeWidth, .strokeDashPattern, .strokeDashOffset, .strokeLineCap, .strokeLineJoin,
        .strokeMiterLimit, .shape, .cornerRadius, .renderTransform, .barBackgroundColor, .barForegroundColor,
        .drawable, .scrollOffset, .clipsContent, .ignoresInput, .letsInputThrough, .pointerStyle,
        .horizontalContentAlignment, .verticalContentAlignment,
    ]).union(transformProperties).union(accessibilityProperties)
}
