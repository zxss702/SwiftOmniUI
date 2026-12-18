//
//  WinUIElement+Frames.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// Where the element stands, said to the tree that reads it by the host layer's rule.
/// Design: docs/design/platforms/winui/layout.md#where-a-view-stands
extension WinUIElement: FrameReporter {
    /// Whether the tree reads where this element stands, and it has a view to stand.
    var readsFrame: Bool {
        view != nil && element.readsOwnFrame
    }

    /// Whether this reporter only feeds passive document-space geometry (such as
    /// `.anchorPreference` or `Text` origin) rather than live viewport/reader metrics.
    private var isPassiveDocumentReporter: Bool {
        !element.isGeometryReader
            && element.events[.frameChanged] == nil
            && element.events[.namedFramesChanged] == nil
            && element.events[.safeAreaInsetsChanged] == nil
            && element.events[.scrollGeometryChanged] == nil
    }

    /// Passive document-space reporters (`.anchorPreference` and `Text` origin reports inside a
    /// `WinUIScrollDocument`, whose 14-number `FrameReport` already carries document coordinates)
    /// do not change document coordinates during pure scrolling (`layoutGeneration` unchanged).
    var reportsOnScroll: Bool {
        guard let host, lastReportedLayoutGen == host.runtime.frames.layoutGeneration else { return true }
        guard isPassiveDocumentReporter else { return true }
        if let view, view.isInsideNestedScrollDocument { return true }
        return !element.hasReportedDocumentFrame
    }

    /// Says where the element stands, where that changed (`MountedElement.reportFrame`).
    func reportFrame() {
        guard let host, let view else { return }
        // Defer passive document-space reporters (`.anchorPreference` / selection anchors)
        // while their enclosing scroller is actively moving; `WinUIScrollView` triggers a
        // single coalesced `laidOut()` flush when scrolling rests, avoiding per-frame
        // preference re-reductions across hundreds of lazy rows during fast scroll.
        if isPassiveDocumentReporter, view.isInsideMovingScroller {
            return
        }
        let layoutGeneration = host.runtime.frames.layoutGeneration
        guard view.isAttached(forLayoutGeneration: layoutGeneration) else { return }
        lastReportedLayoutGen = layoutGeneration
        var frame = view.laidOutFrame(forLayoutGeneration: layoutGeneration)
        // Retained navigation pages have no current layout. Their temporary
        // empty attachment must not replace a reader's last real proposal.
        if element.isGeometryReader {
            if frame.width <= 0 || frame.height <= 0 { return }
            // GeometryReader preserves the full safe-area proposal so inner
            // ScrollViews can extend behind in-bounds safe-area bars, but
            // GeometryProxy.size reports the safe region (matching SwiftUI)
            // without double-subtracting outside window chrome.
            if let safe = view.safeAreaContext?.safe {
                frame = Rect(
                    x: frame.x, y: frame.y,
                    width: min(frame.width, safe.width),
                    height: min(frame.height, safe.height))
            }
        }
        if element.readsOnlyDrawingSize {
            element.reportDrawingSize(Size(frame.width, frame.height), in: host.runtime)
            return
        }
        // Text's passive origin report does not read named coordinate spaces.
        // Walking its ancestors per label makes dense scrolling pay for data
        // that no handler consumes.
        let named = element.handler(.namedFramesChanged) == nil ? [] : element.namedSpaceFrames { ancestor in
            guard let ancestorView = (ancestor.native as? WinUIElement)?.view else { return nil }
            let origin = ancestorView.origin
            let frame = ancestorView.laidOutFrame(forLayoutGeneration: layoutGeneration)
            return Rect(x: origin.x, y: origin.y, width: frame.width, height: frame.height)
        }
        if let scroll = view as? WinUIScrollView, element.events[.scrollGeometryChanged] != nil,
           let numbers = scroll.scrollGeometryNumbers {
            element.reportScrollGeometry(numbers, in: host.runtime)
        }
        let reportGeneration = host.runtime.frames.reportGeneration
        element.reportFrame(
            view.frameReport(
                safeArea: host.frameReportCache.safeArea(
                    of: element, in: host, generation: reportGeneration,
                    layoutGeneration: layoutGeneration),
                frame: frame,
                cache: host.frameReportCache, generation: reportGeneration,
                layoutGeneration: layoutGeneration),
            named: named, in: host.runtime,
            geometryInsets: view.safeAreaContext?.insets)
    }
}

extension WinUIScrollView: FramedScroller {}
