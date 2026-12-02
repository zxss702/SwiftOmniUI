// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A ColorPicker: a figure of one colour, which takes the room its layout gives it and asks for none.
@MainActor
final class WinUIColorBoxView: WinUIView {
    init() {
        super.init(reportsAllocationFromArrange: true) { number in swiftomniui_winui_color_box_make(number) }
    }

    /// A solid color box stretches to its arranged bounds and carries no intrinsic size.
    override func measure(width: Double?, height: Double?) -> LayoutSize { .zero }
    override func prepareMeasure(width: Double, height: Double? = nil) {}

    /// The box's colour, and the radii of its corners - one for all four, or four in SwiftOmniUI's order: top left,
    /// top right, bottom left, bottom right; nil draws no colour.
    func apply(color: HostValue?, corners: HostValue?) {
        let radii = BoxArithmetic.clockwise(corners.flatMap(CornerRadius.init(propValue:)))
        swiftomniui_winui_color_box_set(handle, color?.argb ?? 0, radii)
    }
}
