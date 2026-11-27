// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)
import AppKit
import SwiftUI

extension View {
    /// Handles and consumes scroll input over this view. The delta is in logical
    /// points, positive towards the right and bottom of the scrollable area.
    /// A discrete wheel step is 40 points. Momentum is not delivered.
    public func onScrollDelta(perform action: @escaping (CGSize) -> Void) -> some View {
        background(ScrollDeltaMonitor(action: action).allowsHitTesting(false))
    }
}

private struct ScrollDeltaMonitor: NSViewRepresentable {
    @Environment(\.isEnabled) var isEnabled
    let action: (CGSize) -> Void

    func makeNSView(context: Context) -> MonitorView {
        MonitorView()
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.action = isEnabled ? action : nil
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.stopMonitoring()
    }

    final class MonitorView: NSView {
        var action: ((CGSize) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self else { return event }
                return self.handleScroll(event)
            }
        }

        func stopMonitoring() {
            guard let monitor else { return }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }

        private func handleScroll(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window, !isHiddenOrHasHiddenAncestor,
                  visibleRect.contains(convert(event.locationInWindow, from: nil)),
                  let action else { return event }

            // Normalize AppKit's axes to the shared right/down-positive convention.
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 40
            let delta = CGSize(width: event.scrollingDeltaX * scale,
                               height: -event.scrollingDeltaY * scale)
            guard delta.width.isFinite, delta.height.isFinite,
                  delta.width != 0 || delta.height != 0 else { return event }
            if event.momentumPhase.isEmpty {
                action(delta)
            }
            return nil
        }
    }
}
#endif
