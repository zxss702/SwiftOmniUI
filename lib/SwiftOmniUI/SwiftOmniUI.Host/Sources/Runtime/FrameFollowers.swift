//
//  FrameFollowers.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/7.
//

@_spi(Host) import SwiftOmniUICore

/// A scroller the display's frames serve while it moves or has something to say.
@_spi(Host) @MainActor public protocol FramedScroller: AnyObject {
    /// Whether it still wants the display's frames.
    var wantsFrames: Bool { get }

    /// Says what the frame at `now` saw it do.
    func frame(now: Double)
}

/// An element whose frame the tree reads.
@_spi(Host) @MainActor public protocol FrameReporter: AnyObject {
    /// Whether scrolling alone (with no layout generation change) can change what this reporter feeds.
    var reportsOnScroll: Bool { get }

    /// Says where it stands, where that changed.
    func reportFrame()
}

extension FrameReporter {
    public var reportsOnScroll: Bool { true }
}

/// What the display's frames serve besides the core's cycle: every scroller moving or with something to say, and
/// every element whose frame the tree reads - each in the order its view was made, as one user's transaction a
/// frame.
/// Design: docs/design/host/runtime.md#where-a-view-stands
@_spi(Host) @MainActor public final class FrameFollowers {
    private unowned let runtime: HostRuntime
    private var scrollers: [Int64: HeldScroller] = [:]
    private var sortedScrollerOrders: [Int64] = []
    private var scrollersDirty = false
    private var reporters: [Int64: HeldReporter] = [:]
    private var sortedReporterOrders: [Int64] = []
    private var reportersDirty = false
    private var moved = false
    /// A completed-layout reporting batch. Native adapters may share ancestor
    /// reads within this transaction, but never across a later layout or scroll.
    public private(set) var reportGeneration: UInt64 = 0

    private struct HeldScroller {
        weak var scroller: (any FramedScroller)?
    }

    private struct HeldReporter {
        weak var reporter: (any FrameReporter)?
    }

    init(runtime: HostRuntime) {
        self.runtime = runtime
    }

    /// Keeps the display's frames coming for `scroller`, made `order`th, until it stands and has said everything.
    public func serve(_ scroller: any FramedScroller, order: Int64) {
        if scrollers[order] == nil { scrollersDirty = true }
        scrollers[order] = HeldScroller(scroller: scroller)
        runtime.displayCycle.hold()
    }

    /// Follows where `reporter`, made `order`th, stands while `reads` - letting it go once the tree reads it no
    /// more.
    public func follow(_ reporter: any FrameReporter, order: Int64, reads: Bool) {
        guard reads != (reporters[order] != nil) else { return }
        reporters[order] = reads ? HeldReporter(reporter: reporter) : nil
        if reads {
            reportersDirty = true
            laidOut()
        } else {
            sortedReporterOrders.removeAll { $0 == order }
        }
    }

    /// A layout moved: report it when the host finishes layout, or on the next display frame.
    public private(set) var layoutGeneration: UInt64 = 0
    private var lastReportedLayoutGeneration: UInt64 = .max

    public func laidOut() {
        layoutGeneration &+= 1
        guard !reporters.isEmpty, !moved else { return }
        moved = true
        runtime.displayCycle.hold()
    }

    public func scrolled() {
        guard !reporters.isEmpty, !moved else { return }
        moved = true
        runtime.displayCycle.hold()
    }

    /// Whether a frame read may have moved since the last report.
    public var hasPendingReports: Bool { moved }

    /// Whether a scroller moves or has something to say, or a frame read may have moved.
    public var wantsFrames: Bool {
        moved || scrollers.values.contains { $0.scroller?.wantsFrames == true }
    }

    private func reportFrames() {
        guard moved else { return }
        moved = false
        let scrollOnly = (lastReportedLayoutGeneration == layoutGeneration)
        lastReportedLayoutGeneration = layoutGeneration
        reportGeneration &+= 1
        if reportersDirty {
            sortedReporterOrders = reporters.keys.sorted()
            reportersDirty = false
        }
        var stale = false
        for order in sortedReporterOrders {
            guard let reporter = reporters[order]?.reporter else {
                reporters[order] = nil
                stale = true
                continue
            }
            if scrollOnly && !reporter.reportsOnScroll { continue }
            reporter.reportFrame()
        }
        if stale { sortedReporterOrders.removeAll { reporters[$0] == nil } }
    }

    /// Reports a completed native layout before it is painted, without advancing scrollers.
    public func commitLayout() {
        guard moved else { return }
        // Layout feedback belongs to the frame being arranged, even when
        // measurement took time. Reentrant reports retain the same scope.
        let outer = runtime.displayCycle.layingOut
        runtime.displayCycle.layingOut = true
        defer {
            runtime.displayCycle.layingOut = outer
            if !outer { runtime.displayCycle.hold() }
        }
        runtime.performUserTransaction { reportFrames() }
    }

    /// Lets every moving scroller say what the frame at `now` saw it do, then every reporter say where it stands,
    /// each in the order it was made, as one user's transaction.
    public func commit(now: Double) {
        guard !scrollers.isEmpty || moved else { return }
        runtime.performUserTransaction {
            if scrollersDirty {
                sortedScrollerOrders = scrollers.keys.sorted()
                scrollersDirty = false
            }
            var staleScrollers = false
            for order in sortedScrollerOrders {
                guard let scroller = scrollers[order]?.scroller else {
                    scrollers[order] = nil
                    staleScrollers = true
                    continue
                }
                scroller.frame(now: now)
                if !scroller.wantsFrames {
                    scrollers[order] = nil
                    staleScrollers = true
                }
            }
            if staleScrollers { sortedScrollerOrders.removeAll { scrollers[$0] == nil } }

            reportFrames()
        }
    }
}
