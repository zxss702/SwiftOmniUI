//
//  GTKDoorbell.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/2.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIGTK

/// The doorbell posts core work directly to GLib's main loop.
/// Design: docs/design/platforms/gtk/runtime.md#the-doorbell
enum GTKDoorbell {
    /// Registers the main loop's thread-safe post.
    @MainActor static func install() {
        CoreLink().postTurns(with: { GTKDoorbell.postTurn() })
    }

    /// Posts one turn to the main loop, at input's priority, so it lands before the next paint.
    nonisolated static func postTurn() {
        g_idle_add_full(G_PRIORITY_DEFAULT, { _ in
            MainActor.assumeIsolated { GTKRenderer.shared?.runtime.pump.turn() }
            return 0
        }, nil, nil)
    }
}

extension GTKDoorbell {
    /// Runs `work` right after GTK's layout phase, before paint, so safe-area
    /// bar metrics and scroll insets settle in the same resize frame. Keeps the
    /// idle callback when no frame-clock layout is active.
    @MainActor static func beforePaint(_ work: @escaping @MainActor () -> Void) {
        let needsIdle = prePaint.isEmpty && pending.isEmpty
        prePaint.append(work)
        guard needsIdle else { return }
        scheduleIdle()
    }

    @MainActor static func commitBeforePaint() {
        guard !committingBeforePaint, !prePaint.isEmpty else { return }
        committingBeforePaint = true
        defer { committingBeforePaint = false }
        let ready = prePaint
        prePaint = []
        for work in ready { work() }
    }

    /// Runs `work` once GTK has laid the frame out: at the priority after its layout and paint, then a turn.
    @MainActor static func afterLayout(_ work: @escaping @MainActor () -> Void) {
        let needsIdle = pending.isEmpty && prePaint.isEmpty
        pending.append(work)
        guard needsIdle else { return }
        scheduleIdle()
    }

    @MainActor private static func scheduleIdle() {
        g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, { _ in
            MainActor.assumeIsolated {
                GTKDoorbell.commitBeforePaint()
                let works = GTKDoorbell.pending
                GTKDoorbell.pending = []
                for work in works { work() }
                GTKRenderer.shared?.runtime.pump.turn()
            }
            return 0
        }, nil, nil)
    }

    /// Work waiting for the frame-clock layout phase before paint.
    @MainActor private static var prePaint: [@MainActor () -> Void] = []
    @MainActor private static var committingBeforePaint = false

    /// Work waiting for the frame's layout.
    @MainActor private static var pending: [@MainActor () -> Void] = []
}
