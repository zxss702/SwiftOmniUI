//
//  GTKElement+Frames.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/3.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// Where the element stands, said to the tree that reads it by the host layer's rule.
/// Design: docs/design/platforms/gtk/layout.md#where-a-view-stands
extension GTKElement: FrameReporter {
    /// Whether the tree reads where this element stands, and it has a view to stand.
    var readsFrame: Bool {
        view != nil && element.readsOwnFrame
    }

    /// Says where the element stands, where that changed (`MountedElement.reportFrame`); nothing while it stands
    /// nowhere yet.
    func reportFrame() {
        if element.readsOnlyDrawingSize {
            guard let host, let size = view?.drawingSize() else { return }
            element.reportDrawingSize(size, in: host.runtime)
            return
        }
        guard let host, var numbers = view?.frameReport() else { return }
        if element.isGeometryReader, let safe = view?.safeAreaContext?.safe, numbers.count >= 4 {
            numbers[2] = min(numbers[2], safe.width)
            numbers[3] = min(numbers[3], safe.height)
        }
        if let scroll = view as? GTKScrollView, element.events[.scrollGeometryChanged] != nil {
            element.reportScrollGeometry(scroll.scrollGeometryNumbers, in: host.runtime)
        }
        let named = element.handler(.namedFramesChanged) == nil ? [] : element.namedSpaceFrames {
            ($0.native as? GTKElement)?.view?.windowRect()
        }
        element.reportFrame(numbers, named: named, in: host.runtime,
                            geometryInsets: view?.safeAreaContext?.insets)
    }
}

extension GTKScrollView: FramedScroller {}
