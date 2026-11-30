// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A ProgressBar: WinUI's `ProgressBar`, how far along from 0 to 1.
@MainActor
final class WinUIProgressBarView: WinUIView {
    override var takesDirection: Bool { true }
    private var circular = false

    init() {
        super.init { _ in swiftomniui_winui_progress_bar_make() }
    }

    override func measure(width: Double?, height: Double?) -> LayoutSize {
        let native = super.measure(width: width, height: height)
        // Before loading its template XAML can report no height for a
        // determinate bar. Reserve the standard track rather than letting its
        // container clip the real native track to a zero-height slot.
        guard !circular, native.height <= 0 else { return native }
        let available = height.flatMap { $0.isFinite ? $0 : nil } ?? .infinity
        return LayoutSize(width: native.width, height: min(swiftomniui_winui_track_minimum_height(handle, false), max(0, available)))
    }

    /// How far along, from 0 to 1: a share past either end standing at that end.
    func setProgress(_ progress: Double) {
        swiftomniui_winui_progress_bar_set(handle, ValueArithmetic.share(progress))
    }

    /// How far along WinUI shows it.
    var progress: Double { swiftomniui_winui_progress_bar_value(handle) }

    func setProgressStyle(_ style: String?) {
        let drawsRing = style == "circular" || style == "ring"
        guard drawsRing != circular else { return }
        circular = drawsRing
        swiftomniui_winui_progress_bar_set_circular(handle, drawsRing)
        invalidateMeasure()
    }

    var nativeProgressStyle: String {
        guard let ring = swiftomniui_winui_progress_bar_ring(handle) else { return "bar" }
        swiftomniui_winui_release(ring)
        return "ring"
    }
}
