// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

#if canImport(SwiftUI)
import SwiftUI
#else
import SwiftOmniUICore
#endif

extension View {
    /// Places a bar in the top or bottom safe area, using native safe-area
    /// chrome where available and an inset with the same layout elsewhere.
    @ViewBuilder public func safeAreaChrome<Bar: View>(
        edge: VerticalEdge, alignment: HorizontalAlignment = .center,
        spacing: Double? = nil, @ViewBuilder content: () -> Bar
    ) -> some View {
        #if canImport(SwiftUI)
        if #available(macOS 26, iOS 26, tvOS 26, watchOS 26, visionOS 26, *) {
            safeAreaBar(edge: edge, alignment: alignment, spacing: spacing.map { CGFloat($0) }, content: content)
        } else {
            safeAreaInset(edge: edge, alignment: alignment, spacing: spacing.map { CGFloat($0) }, content: content)
        }
        #else
        safeAreaInset(edge: edge, alignment: alignment, spacing: spacing, content: content)
        #endif
    }

    #if !canImport(SwiftUI)
    /// Controls the native toolbar background without hiding its items.
    public func toolbarBackgroundVisibility(
        _ visibility: Visibility, for bars: ToolbarPlacement = .automatic
    ) -> some View {
        toolbarBackground(visibility, for: bars)
    }
    #endif
}
