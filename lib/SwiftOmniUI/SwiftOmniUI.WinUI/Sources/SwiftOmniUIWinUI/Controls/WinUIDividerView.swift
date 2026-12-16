// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A native rectangle whose fill follows WinUI's separator theme resource.
/// The host's divider axis supplies its thickness and expanding dimension.
@MainActor
final class WinUIDividerView: WinUIView {
    /// Theme-aware divider sentinel resolved in `DisplayLayer.cpp` (`0x15FFFFFF` dark / `0x0F000000` light).
    private static let themeDividerColorSentinel: UInt32 = 0x0100_0001

    init(gpuOnly: Bool = false) {
        if gpuOnly {
            super.init(gpuLeafReportsAllocationFromArrange: true) { _ in swiftomniui_winui_divider_make() }
        } else {
            super.init(reportsAllocationFromArrange: true) { _ in swiftomniui_winui_divider_make() }
        }
    }

    override var canRecycle: Bool {
        !hasNativeHandle && isLayoutOnly && canRecycleBase
    }

    override var drawsIntoHostDisplayList: Bool {
        isLayoutOnly
    }

    override func emitDisplayItems(into list: inout DisplayList, origin: Point, size: LayoutSize) {
        guard size.width > 0, size.height > 0, opacity > 0 else { return }
        list.append(.roundedRect(
            rect: Rect(x: origin.x, y: origin.y, width: size.width, height: size.height),
            topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 0,
            fill: .solid(Self.themeDividerColorSentinel),
            stroke: .none,
            strokeWidth: 0,
            opacity: opacity))
    }

    /// The separator takes its allocated room without adding an intrinsic size to the containing stack.
    override func measure(width: Double?, height: Double?) -> LayoutSize {
        return LayoutSize(width: 0, height: 0)
    }

    override func prepareMeasure(width: Double, height: Double? = nil) {}
}
