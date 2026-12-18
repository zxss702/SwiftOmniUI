//
//  WinUIProgressBarView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A ProgressBar: WinUI's `ProgressBar`, how far along from 0 to 1.
@MainActor
final class WinUIProgressBarView: WinUIView {
    override var isPlatformViewOverlay: Bool { true }
    override var takesDirection: Bool { true }
    private var circular = false

    init() {
        super.init { _ in swiftomniui_winui_progress_bar_make() }
    }

    override func measure(width: Double?, height: Double?) -> LayoutSize {
        let native = super.measure(width: width, height: height)
        guard !circular else { return native }
        // WinUI's detached ProgressBar may report no size until its template is
        // loaded. Give the track its offered width and reserve its standard
        // height meanwhile.
        let trackWidth = width.flatMap { $0.isFinite ? $0 : nil } ?? native.width
        let offeredHeight = height.flatMap { $0.isFinite ? $0 : nil } ?? .infinity
        let trackHeight = native.height > 0 ? native.height : min(swiftomniui_winui_track_minimum_height(handle, false), max(0, offeredHeight))
        return LayoutSize(width: max(0, trackWidth), height: trackHeight)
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

    override func prepareForRecycle() {
        setProgress(0)
        setProgressStyle(nil)
        super.prepareForRecycle()
    }
}
