//
//  WinUILayoutEngine.swift
//  SwiftOmniUI
//
//  Single-pass self-owned layout coordinator, dirty-boundary pruner, in-memory
//  window-space geometry table, and Platform View batch overlay emitter.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

@MainActor
final class WinUILayoutEngine {
    static let shared = WinUILayoutEngine()

    private(set) var passGeneration: UInt64 = 1
    private(set) var originGeneration: UInt64 = 1
    private(set) var runningPass = false
    private var rootChromeOffsetY: Double = 0
    private(set) var activeRootHost: SwiftOmniUIObjectRef?
    private(set) weak var activeRootWindow: WinUIWindow?

    /// Live top-down pure-memory coordinate & paint-state stack during a RootHost pass.
    var currentWindowOrigin = Point(x: 0, y: 0)
    var currentWindowClip: Rect?
    var currentOpacity: Double = 1.0
    var insideScrollSurface = false
    private var nextZOrder: Int32 = 10

    private var dirtyRoots: [ObjectIdentifier: WinUILayoutView] = [:]
    private var platformBatch: [SwiftOmniUIPlatformViewRect] = []
    private var arrangedInPass: [Int64: (gen: UInt64, width: Double, height: Double)] = [:]
    private var flushScheduled = false
    private var hasCommittedPlatformViews = false

    /// In-memory window-space geometry populated during the current layout generation
    /// so GeometryReader, AnchorPreference, and selection geometry avoid per-node COM calls.
    private struct FrameEntry {
        var generation: UInt64
        var frame: Rect
    }
    private struct OriginEntry {
        var generation: UInt64
        var windowOrigin: Point
    }
    private var framesByView: [Int64: FrameEntry] = [:]
    private var originsByView: [Int64: OriginEntry] = [:]

    func beginPass() {
        passGeneration &+= 1
        originGeneration &+= 1
        platformBatch.removeAll(keepingCapacity: true)
    }

    func invalidateWindowOrigins() {
        originGeneration &+= 1
    }

    func allocateZOrder() -> Int32 {
        let z = nextZOrder
        nextZOrder &+= 1
        return z
    }

    func markArrangedInCurrentPass(_ viewNumber: Int64, width: Double, height: Double) {
        arrangedInPass[viewNumber] = (passGeneration, width, height)
    }

    /// Consumes a one-shot deduplication token for the immediate XAML follow-up `ArrangeOverride`
    /// after `runRootPass`, ensuring future XAML arrange passes are never suppressed.
    func consumeArrangedInCurrentPass(_ viewNumber: Int64, width: Double, height: Double) -> Bool {
        guard let entry = arrangedInPass.removeValue(forKey: viewNumber),
              entry.gen == passGeneration else { return false }
        return abs(entry.width - width) < 0.5 && abs(entry.height - height) < 0.5
    }

    /// Native split slots choose the column size. Enter the column's coordinate
    /// space only for its actual callback, including nested three-column layouts.
    func arrangeNative(_ layout: WinUILayoutView, width: Double, height: Double) {
        guard !consumeArrangedInCurrentPass(layout.number, width: width, height: height) else { return }
        let previous = currentWindowOrigin
        if runningPass, let split = layout.nativeLayoutOwner as? WinUISplitView,
           let offset = layout.layoutOffset(relativeTo: split) {
            currentWindowOrigin = Point(x: previous.x + offset.x, y: previous.y + offset.y)
            recordGeometry(viewNumber: layout.number, windowOrigin: currentWindowOrigin,
                           frame: Rect(0, 0, width, height))
        }
        defer { currentWindowOrigin = previous }
        layout.arrange(width: width, height: height)
    }

    func recordGeometry(viewNumber: Int64, windowOrigin: Point, frame: Rect) {
        // Only a Swift-driven pass walks the window-origin stack. Native
        // Arrange callbacks can run after a resize with the last root's chrome
        // offset still on that stack. Keep the local frame, never that origin.
        if runningPass {
            recordWindowOrigin(viewNumber: viewNumber, windowOrigin: windowOrigin)
        } else {
            originsByView.removeValue(forKey: viewNumber)
        }
        recordFrame(viewNumber: viewNumber, frame: frame)
    }

    func recordWindowOrigin(viewNumber: Int64, windowOrigin: Point) {
        originsByView[viewNumber] = OriginEntry(generation: originGeneration, windowOrigin: windowOrigin)
    }

    func recordFrame(viewNumber: Int64, frame: Rect) {
        framesByView[viewNumber] = FrameEntry(generation: passGeneration, frame: frame)
    }

    func cachedWindowOrigin(for viewNumber: Int64) -> Point? {
        guard let entry = originsByView[viewNumber], entry.generation == originGeneration else { return nil }
        return entry.windowOrigin
    }

    func cachedFrame(for viewNumber: Int64) -> Rect? {
        guard let entry = framesByView[viewNumber], entry.generation == passGeneration else { return nil }
        return entry.frame
    }

    func forgetGeometry(for viewNumber: Int64) {
        framesByView.removeValue(forKey: viewNumber)
        originsByView.removeValue(forKey: viewNumber)
        arrangedInPass.removeValue(forKey: viewNumber)
    }

    func markDirty(_ layout: WinUILayoutView) {
        dirtyRoots[ObjectIdentifier(layout)] = layout
        if !flushScheduled {
            flushScheduled = true
            WinUIDoorbell.afterPass { [weak self] in
                guard let self else { return }
                self.flushScheduled = false
                self.flushDirtyRoots()
            }
        }
    }

    /// Executes a single-pass self-owned layout directly from the window's `SwiftOmniUIRootHost`
    /// in pure Swift memory, accumulating window-space geometry and Platform View overlay rects,
    /// then committing all Platform Views in one C++ batch.
    func runRootPass(root: WinUILayoutView, width: Double, height: Double, window: WinUIWindow) {
        guard !runningPass, !root.isDetached, !root.isPooled, width > 0, height > 0 else { return }
        runningPass = true
        // The native client can already be at the next drag position.
        // Measure the chrome and content against the same root allocation.
        let chromeY = window.chromeHeight(forWidth: width)
        rootChromeOffsetY = chromeY
        activeRootHost = window.rootHost
        activeRootWindow = window
        currentWindowOrigin = Point(x: 0, y: chromeY)
        currentWindowClip = nil
        currentOpacity = 1.0
        insideScrollSurface = false
        nextZOrder = 10
        defer {
            runningPass = false
            rootChromeOffsetY = 0
            activeRootHost = nil
            activeRootWindow = nil
            currentWindowClip = nil
            insideScrollSurface = false
        }
        // This pass satisfies pending work for this root. Keep invalidations
        // raised during arrange for the next pass.
        dirtyRoots.removeValue(forKey: ObjectIdentifier(root))
        beginPass()
        root.arrange(width: width, height: height)
        markArrangedInCurrentPass(root.number, width: width, height: height)
        commitPlatformViews(to: window.rootHost, forceCollapseEmpty: hasCommittedPlatformViews)
    }

    /// Attempts a self-owned single-pass layout strictly within `root` when its
    /// outer allocated size is unchanged (dirty-bit boundary pruning), skipping
    /// upward XAML `InvalidateMeasure` / `UpdateLayout` cascades.
    @discardableResult
    func trySubtreePass(root: WinUILayoutView) -> Bool {
        guard !runningPass, !root.isDetached, !root.isPooled, !root.isLayoutOnly,
              root.hasNativeArrangement,
              root.allocatedBounds.width > 0, root.allocatedBounds.height > 0 else {
            return false
        }
        let targetW = root.allocatedBounds.width
        let targetH = root.allocatedBounds.height
        let lv = root.sourceElement?.layoutValues
        let fixedOuterSize = (lv?.width.map { abs($0 - targetW) < 0.5 } ?? false)
            && (lv?.height.map { abs($0 - targetH) < 0.5 } ?? false)
        if !fixedOuterSize {
            let measured = root.naturalSize(proposal: ProposedViewSize(width: targetW, height: targetH))
            guard abs(measured.width - targetW) < 0.5 && abs(measured.height - targetH) < 0.5 else {
                return false
            }
        }
        // Resolve the attached root before enabling this pass's geometry cache.
        let savedOrigin = root.origin
        runningPass = true
        let owningWindow = root.sourceElement?.winUI.owningWindow
        activeRootHost = nil // Subtree-only pass does not collapse unrelated window Platform Views.
        activeRootWindow = owningWindow
        currentWindowOrigin = savedOrigin
        currentWindowClip = nil
        currentOpacity = 1.0
        insideScrollSurface = root is WinUIScrollView || root is WinUIScrollDocument
        nextZOrder = 10
        defer {
            runningPass = false
            activeRootHost = nil
            activeRootWindow = nil
            currentWindowClip = nil
            insideScrollSurface = false
        }
        beginPass()
        root.arrange(width: targetW, height: targetH)
        markArrangedInCurrentPass(root.number, width: targetW, height: targetH)
        return true
    }

    func recordPlatformView(
        handle: SwiftOmniUIObjectRef,
        frame: Rect,
        clip: Rect?,
        opacity: Double,
        zIndex: Int32,
        visible: Bool
    ) {
        let hasClip = clip != nil
        let c = clip ?? Rect(0, 0, 0, 0)
        platformBatch.append(SwiftOmniUIPlatformViewRect(
            handle: handle,
            x: Float(frame.x),
            y: Float(frame.y - rootChromeOffsetY),
            width: Float(max(0, frame.width)),
            height: Float(max(0, frame.height)),
            clipL: Float(max(0, c.x - frame.x)),
            clipT: Float(max(0, c.y - frame.y)),
            clipR: Float(max(0, (frame.x + frame.width) - (c.x + c.width))),
            clipB: Float(max(0, (frame.y + frame.height) - (c.y + c.height))),
            opacity: Float(opacity),
            zIndex: zIndex,
            visible: visible,
            hasClip: hasClip
        ))
    }

    func commitPlatformViews(to rootHost: SwiftOmniUIObjectRef, forceCollapseEmpty: Bool = false) {
        if platformBatch.isEmpty {
            if forceCollapseEmpty {
                swiftomniui_winui_root_commit_platform_views(rootHost, nil, 0)
                hasCommittedPlatformViews = false
            }
            return
        }
        hasCommittedPlatformViews = true
        platformBatch.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            swiftomniui_winui_root_commit_platform_views(rootHost, base, Int32(buf.count))
        }
        platformBatch.removeAll(keepingCapacity: true)
    }

    func detachPlatformView(handle: SwiftOmniUIObjectRef, from rootHost: SwiftOmniUIObjectRef?) {
        guard let rootHost else { return }
        swiftomniui_winui_root_detach_platform_view(rootHost, handle)
    }

    /// Runs a self-owned single-pass layout across any explicitly dirtied roots
    /// without invoking XAML `UpdateLayout`; falls back to native invalidation only if a
    /// bounded subtree's natural size actually changed.
    func flushDirtyRoots() {
        guard !runningPass, !dirtyRoots.isEmpty else { return }
        flushScheduled = false
        let pending = Array(dirtyRoots.values)
        dirtyRoots.removeAll(keepingCapacity: true)
        var didRunAny = false
        for layout in pending {
            guard !layout.isDetached, !layout.isPooled, !layout.isLayoutOnly else { continue }
            if layout.placingLayout == nil && layout.nativeLayoutOwner == nil && layout.nativeContentOwner == nil,
               let win = layout.sourceElement?.winUI.owningWindow,
               win.content === layout,
               layout.sourceElement?.value(.width)?.number == nil,
               layout.sourceElement?.value(.height)?.number == nil,
               layout.allocatedBounds.width > 0, layout.allocatedBounds.height > 0 {
                runRootPass(
                    root: layout,
                    width: layout.allocatedBounds.width,
                    height: layout.allocatedBounds.height,
                    window: win)
                didRunAny = true
            } else if trySubtreePass(root: layout) {
                didRunAny = true
            } else {
                layout.invalidateMeasurements(fromDescendant: false, allowEnginePrune: false)
            }
        }
        if didRunAny {
            WinUIRenderer.shared?.runtime.frames.laidOut()
            WinUIRenderer.shared?.commitSettledLayout()
        }
    }
}
