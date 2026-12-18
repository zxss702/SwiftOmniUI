//
//  WinUIActivityIndicatorView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/11/30.
//

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// An ActivityIndicator: WinUI's `ProgressRing`, turning while its work runs.
@MainActor
final class WinUIActivityIndicatorView: WinUIView {
    override var isPlatformViewOverlay: Bool { true }
    private var diameter = 24.0
    private var linear = false

    init() {
        // The frame belongs to the allocation; the native animation keeps its
        // control-size diameter inside that room.
        super.init(allocation: { swiftomniui_winui_progress_ring_allocation_make($0) }) {
            _ in swiftomniui_winui_progress_ring_make()
        }
    }

    /// Size the native ring itself, so a compact frame does not clip a 24-DIP template.
    func setControlSize(_ size: ControlSize?) {
        let diameter: Double
        switch size ?? .regular {
        case .mini: diameter = 12
        case .small: diameter = 16
        case .regular: diameter = 24
        case .large: diameter = 32
        case .extraLarge: diameter = 48
        }
        guard diameter != self.diameter else { return }
        self.diameter = diameter
        swiftomniui_winui_progress_ring_set_size(handle, diameter)
        invalidateMeasure()
    }

    func setProgressStyle(_ style: String?) {
        let drawsBar = style == "linear" || style == "bar"
        guard drawsBar != linear, swiftomniui_winui_progress_ring_set_linear(handle, drawsBar, diameter) else { return }
        linear = drawsBar
        invalidateMeasure()
    }

    var nativeProgressStyle: String {
        guard let bar = swiftomniui_winui_progress_ring_bar(handle, nil) else { return "spinner" }
        swiftomniui_winui_release(bar)
        return "bar"
    }

    /// Whether it turns.
    func setRunning(_ running: Bool) {
        swiftomniui_winui_progress_ring_set_running(handle, running)
    }

    /// Whether WinUI turns it.
    var isRunning: Bool { swiftomniui_winui_progress_ring_running(handle) }
}
