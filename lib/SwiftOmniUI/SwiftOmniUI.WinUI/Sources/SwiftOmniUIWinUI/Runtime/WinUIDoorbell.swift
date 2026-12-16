//
//  WinUIDoorbell.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/11/22.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// The doorbell posts core work directly to the UI thread's queue.
/// Design: docs/design/platforms/winui/runtime.md#the-doorbell
enum WinUIDoorbell {
    /// Each posted turn reaches the host through the relay's `turn`.
    @MainActor static func install() {
        CoreLink().postTurns(with: { swiftomniui_winui_post_turn() })
    }

    /// A turn the relay posted: the work a layout pass left, then the turn.
    @MainActor static func turn() {
        commitPending()
        WinUIRenderer.shared?.runtime.pump.turn()
    }

    /// Also drained by CompositionTarget.Rendering: realization and measurement
    /// must not wait for the ordinary dispatcher turn while input keeps arriving.
    @MainActor static func commitPending() {
        guard WinUIView.arranging == 0, WinUIView.measuring == 0 else { return }
        let works = pending
        pending = []
        for work in works { work() }
        commitInitialLayout()
    }
}

extension WinUIDoorbell {
    /// A stack can use the native allocation as soon as LayoutUpdated fires.
    /// Keep the ordinary turn as a fallback when the allocation is already set.
    @MainActor static func afterInitialLayout(_ work: @escaping @MainActor () -> Void) {
        let needsTurn = initialLayout.isEmpty && pending.isEmpty
        initialLayout.append(work)
        if needsTurn { swiftomniui_winui_post_turn() }
        WinUIRenderer.shared?.runtime.displayCycle.hold()
    }

    @MainActor static func commitInitialLayout() {
        guard !committingInitialLayout, !initialLayout.isEmpty,
              WinUIView.arranging == 0, WinUIView.measuring == 0 else { return }
        committingInitialLayout = true
        defer { committingInitialLayout = false }
        let ready = initialLayout
        initialLayout = []
        for work in ready { work() }
    }

    @MainActor private static var initialLayout: [@MainActor () -> Void] = []
    @MainActor private static var committingInitialLayout = false

    /// Runs `work` in the next turn posted, once the layout pass under way is over: what a pass decides - a split
    /// view's first room - is said once WinUI has finished laying out.
    @MainActor static var workObserver: ((String, Double) -> Void)?

    @MainActor static func afterPass(_ work: @escaping @MainActor () -> Void, caller: StaticString = #function) {
        let needsTurn = pending.isEmpty && initialLayout.isEmpty
        if workObserver != nil {
            pending.append {
                let start = WinUIFrameClock.monotonic()
                work()
                workObserver?(String(describing: caller), WinUIFrameClock.monotonic() - start)
            }
        } else {
            pending.append(work)
        }
        if needsTurn { swiftomniui_winui_post_turn() }
        WinUIRenderer.shared?.runtime.displayCycle.hold()
    }

    /// Selection glyph geometry follows painting. Keeping it in the normal
    /// layout queue lets a large table continually post normal-priority work
    /// ahead of the native frame which would first paint that table.
    @MainActor static func afterMetadata(_ work: @escaping @MainActor () -> Void, caller: StaticString = #function) {
        if workObserver != nil {
            metadata.append {
                let start = WinUIFrameClock.monotonic()
                work()
                workObserver?(String(describing: caller), WinUIFrameClock.monotonic() - start)
            }
        } else { metadata.append(work) }
        requestMetadataTurn()
    }

    @MainActor private static func requestMetadataTurn() {
        guard !metadataTurnQueued, metadataIndex < metadata.count else { return }
        metadataTurnQueued = true
        if !swiftomniui_winui_post_metadata({ MainActor.assumeIsolated { WinUIDoorbell.commitMetadata() } }) {
            afterPass { commitMetadata() }
        }
    }

    @MainActor private static func commitMetadata() {
        metadataTurnQueued = false
        guard WinUIView.arranging == 0, WinUIView.measuring == 0 else { requestMetadataTurn(); return }
        guard metadataIndex < metadata.count else { return }
        let work = metadata[metadataIndex]
        metadata[metadataIndex] = nil
        metadataIndex += 1
        // One label per native turn. Return to input/rendering before taking
        // another owner's label as well; no elapsed-time work budget is used.
        if metadataIndex == metadata.count {
            metadata.removeAll(keepingCapacity: true)
            metadataIndex = 0
        } else if metadataIndex >= 64, metadataIndex >= metadata.count / 2 {
            metadata.removeFirst(metadataIndex)
            metadataIndex = 0
        }
        work?()
        requestMetadataTurn()
    }

    @MainActor static var hasPendingWork: Bool {
        !pending.isEmpty || !initialLayout.isEmpty || metadataIndex < metadata.count
    }

    @MainActor private static var metadata: [(@MainActor () -> Void)?] = []
    @MainActor private static var metadataIndex = 0
    @MainActor private static var metadataTurnQueued = false

    /// Work waiting for the pass under way to end.
    @MainActor private static var pending: [@MainActor () -> Void] = []
}
