//
//  GTKElement+Motion.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/6.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// The element's part in its layout's animation: fading in as it joins, and a change of visibility crossed,
/// both by the host layer's rule.
/// Design: docs/design/host/animation.md#layout-animation
extension GTKElement {
    /// Hands a travelling layout what its children travel under, and tells it a patch reached it.
    func configureLayoutMotion() {
        guard let layout = view as? GTKTravellingLayout else { return }

        layout.places.layoutMotion = host?.runtime.layoutMotion
        layout.places.animation = element.animation
        layout.onConsumeTransition = { [weak element] in element?.consumePlacementTransition() }
        layout.keepArrivalMotion(element.animation)
        layout.places.framesRead = element.framesRead
        layout.places.patchArrived()
    }

    /// Whether the element fades in as it joins a standing layout, by the host layer's rule.
    var fadesIn: Bool {
        view != nil && element.fadesIn(presentsOpacity: GTKTransitionSurface.presents(.opacity, on: type))
    }

    /// Fades the element in as it joins a layout already standing, by the host layer's rule; `room`
    /// is the place it lands at.
    func fadeIn(under animation: Animation, room: Rect) {
        guard fadesIn, let view else { return }
        element.fadeIn(view, room: room, under: animation)
    }

    /// The room its view last stood at, which a removal `move` measures by.
    var departingRoom: Rect? {
        view?.placedFrame
    }

    /// A page leaving a navigation stack rides the platform's own slide: where this element stands on a
    /// `AdwNavigationView` page, that view holds the landing until the slide hides it. Registration runs
    /// nothing - the arrangement after this patch starts the slide.
    func beginNativeDeparture(_ finished: @escaping () -> Void) -> Bool {
        guard element.type == .page, let view,
              let navigation = element.parent?.gtk.view as? GTKNavigationView
        else { return false }
        return navigation.beginDeparture(of: view, finished: finished)
    }

    /// A page's departure rode back: the navigation view lets go of the held landing.
    func cancelNativeDeparture() {
        guard element.type == .page, let view else { return }
        (element.parent?.gtk.view as? GTKNavigationView)?.cancelDeparture(of: view)
    }

    /// Crosses a change of visibility by the host layer's rule; as a fade out ends, the layout closes over it.
    func crossVisibility() {
        guard let view else { return }
        element.crossVisibility(view) { [weak self] in
            (self?.layoutParent?.view as? GTKTravellingLayout)?.places.patchArrived()
            self?.layoutParent?.arrangeChildren()
        }
    }
}

extension GTKView: FadingView {}
