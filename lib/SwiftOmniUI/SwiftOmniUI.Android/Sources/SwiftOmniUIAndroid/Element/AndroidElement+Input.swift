//
//  AndroidElement+Input.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// What the user does to the element's view, reported to the core.
extension AndroidElement {
    /// An event the view raised, with what it carries, to the handler the tree listens with.
    func send(_ event: Event, _ values: [HostValue]) {
        guard let host else { return }
        element.send(event, values, in: host.runtime)
    }

    /// A value the user changed in the view, by the host layer's rule (`reportUserChange`): a radio button's
    /// peers turned off on their own buttons.
    func report(_ property: Prop, _ event: Event, _ value: HostValue) {
        guard let host else { return }
        element.reportUserChange(property, event, value, in: host.runtime) { peer in
            ((peer.native as? AndroidElement)?.view as? AndroidToggleView)?.setOn(false)
        }
    }

    /// The user moved a scroller from `old` to `new`, as the display's frame saw it.
    func scrolled(from old: Point, to new: Point) {
        guard let host else { return }
        element.reportScrolled(from: old, to: new, in: host.runtime)
    }

    /// Whether the tree reads where this element stands (`MountedElement.readsOwnFrame`), where it shows a view.
    var readsFrame: Bool {
        view != nil && element.readsOwnFrame
    }

}

extension AndroidElement: FrameReporter {
    /// Says where the element stands, where that changed (`MountedElement.reportFrame`): its place in its parent as
    /// Android holds it, its corner in the window, and that corner from the page's - under its stack's bar - or the
    /// window's content where no page holds it; nothing before a layout placed it.
    /// Design: docs/design/platforms/android/layout.md#where-a-view-stands
    func reportFrame() {
        guard let host, let view, readsFrame, view.isLaidOut else { return }
        let named = element.namedSpaceFrames { ancestor in
            guard let ancestorView = (ancestor.native as? AndroidElement)?.view, ancestorView.isLaidOut
            else { return nil }
            let corner = ancestorView.cornerInWindow
            let size = ancestorView.standingFrame
            return Rect(x: corner.x, y: corner.y, width: size.width, height: size.height)
        }
        let page = element.enclosing(type: .page).flatMap { ($0.native as? AndroidElement)?.view }
        let content = page.map {
            let corner = $0.cornerInWindow
            let size = $0.standingFrame
            return Rect(x: corner.x, y: corner.y, width: size.width, height: size.height)
        } ?? host.safeArea
        element.reportFrame(
            MountedElement.frameNumbers(place: view.standingFrame, corner: view.cornerInWindow, safeArea: content),
            named: named, in: host.runtime)
    }
}
