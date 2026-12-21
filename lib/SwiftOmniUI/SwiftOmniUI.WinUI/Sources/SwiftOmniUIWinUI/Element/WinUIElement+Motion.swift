//
//  WinUIElement+Motion.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/11/20.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// The element's part in its layout's animation: fading in as it joins, and a change of visibility crossed,
/// both by the host layer's rule.
/// Design: docs/design/host/animation.md#layout-animation
extension WinUIElement {
    /// Hands a travelling layout what its children travel under, and tells it a patch reached it.
    func configureLayoutMotion() {
        guard let layout = view as? WinUITravellingLayout else { return }

        // Keep this dependency in the regular layout flow. Scrollers and lazy
        // viewports allocate their own content, and overlays already use the
        // actual allocation for their decorations.
        switch layout {
        case is WinUIGridView, is WinUIStackView, is WinUIZStackView, is WinUICustomLayoutView:
            layout.usesPresentedRoom = element.isGeometryReader || element.children.contains { child in
                !child.isDeparting && child.bool(.isLayoutDecoration) != true
                    && (child.winUI.view as? WinUILayoutView)?.usesPresentedRoom == true
            }
        default:
            break
        }

        layout.places.layoutMotion = host?.runtime.layoutMotion
        layout.places.animation = element.animation
        layout.onConsumeTransition = { [weak element] in element?.consumePlacementTransition() }
        layout.keepArrivalMotion(element.animation)
        layout.places.framesRead = element.framesRead
        layout.places.patchArrived(departureStartedAt: element.departureStartedAt)
    }

    /// Whether the element fades in as it joins a standing layout, by the host layer's rule.
    var fadesIn: Bool {
        view != nil && element.fadesIn(presentsOpacity: TransitionSurface.presents(.opacity, on: type))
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

    /// Crosses a change of visibility by the host layer's rule; as a fade out ends, the layout closes over it.
    func crossVisibility() {
        guard let view else { return }
        element.crossVisibility(view) { [weak self] in
            (self?.layoutParent?.view as? WinUITravellingLayout)?.places.patchArrived()
            self?.layoutParent?.arrangeChildren()
        }
    }

    /// Fast check for whether `property` can run natively on DirectComposition's DWM thread.
    func prefersCompositorAnimation(for property: Prop, animation: Animation) -> Bool {
        guard let view, !view.isLayoutOnly, !element.readsOwnFrame,
              swiftomniui_winui_animations_enabled(),
              host?.frameClock.isLive == true,
              !animation.isCustom, animation.millis > 0 else {
            return false
        }
        switch property {
        case .opacity, .translationX, .translationY, .scale, .scaleX, .scaleY, .rotation:
            return true
        default:
            return false
        }
    }

    func startCompositorAnimation(
        property: Prop,
        standing: HostValue?,
        target: HostValue?,
        animation: Animation
    ) -> Bool {
        let started = tryAnimateOnCompositor(property: property, from: standing, to: target, animation: animation)
        if started { hasActiveCompositorAnimation = true }
        return started
    }

    /// Offloads compositor-safe visual/transform animations directly to DirectComposition's
    /// independent DWM thread when running on a live display clock (skipping per-frame
    /// Swift DisplayCycle wakeups). TestClock remains on deterministic synchronous sampling.
    ///
    /// Because `WinUIView.writeTransform()` already commits the target transform to XAML
    /// `RenderTransform` (`CompositeTransform`), DirectComposition `Translation`, `Scale`, and
    /// `RotationAngleInDegrees` animate **relative deltas** that settle cleanly to identity
    /// (`{0,0,0}`, `{1,1,1}`, `0`), preventing double-application with `RenderTransform`.
    @discardableResult
    func tryAnimateOnCompositor(
        property: Prop,
        from standing: HostValue?,
        to target: HostValue?,
        animation: Animation
    ) -> Bool {
        guard let view, !view.isLayoutOnly, !element.readsOwnFrame,
              swiftomniui_winui_animations_enabled(),
              host?.frameClock.isLive == true,
              !animation.isCustom, animation.millis > 0 else {
            return false
        }
        let handle = view.presentationHandle
        let size = view.laidOutFrame
        let centerX = element.drawingTransform.pivotX * size.width
        let centerY = element.drawingTransform.pivotY * size.height
        let curveCode: Int32 = switch animation.curve {
        case .linear: 0
        case .sineIn, .cubicIn: 1
        case .sineOut, .cubicOut: 2
        default: 3
        }
        let durationMs = Double(animation.millis)
        let isSpring = animation.law == .spring
        let damping = max(0.05, animation.factor > 0 ? animation.factor : 0.85)

        switch property {
        case .opacity:
            let fromVal = standing?.number ?? view.opacity
            let toVal = target?.number ?? 1.0
            if abs(fromVal - toVal) < 1e-4 { return true }
            if isSpring {
                swiftomniui_winui_compositor_spring_opacity(handle, fromVal, toVal, damping, durationMs)
            } else {
                swiftomniui_winui_compositor_animate_opacity(handle, fromVal, toVal, durationMs, curveCode)
            }
            return true
        case .translationX, .translationY:
            // DirectComposition owns one Translation vector. Starting X and Y
            // as separate animations lets the later axis replace the earlier
            // one, so a diagonal offset travels on only one axis.
            let standingTransform = compositorStandingTransform ?? element.drawingTransform
            var from = compositorTranslationFrom ?? (standingTransform.translationX, standingTransform.translationY)
            var to = compositorTranslationTo ?? (element.drawingTransform.translationX, element.drawingTransform.translationY)
            if property == .translationX {
                from.x = standing?.number ?? from.x
                to.x = target?.number ?? to.x
            } else {
                from.y = standing?.number ?? from.y
                to.y = target?.number ?? to.y
            }
            compositorTranslationFrom = from
            compositorTranslationTo = to
            let deltaX = from.x - to.x
            let deltaY = from.y - to.y
            if abs(deltaX) < 1e-3 && abs(deltaY) < 1e-3 { return true }
            if isSpring {
                swiftomniui_winui_compositor_spring_translation(handle, deltaX, deltaY, 0, 0, damping, durationMs)
            } else {
                swiftomniui_winui_compositor_animate_translation(handle, deltaX, deltaY, 0, 0, durationMs, curveCode)
            }
            return true
        case .scale, .scaleX, .scaleY:
            let standingTransform = compositorStandingTransform ?? element.drawingTransform
            var from = compositorScaleFrom ?? (standingTransform.scaleX, standingTransform.scaleY)
            var to = compositorScaleTo ?? (element.drawingTransform.scaleX, element.drawingTransform.scaleY)
            if property == .scale {
                from.x = standing?.number ?? from.x
                from.y = standing?.number ?? from.y
                to.x = target?.number ?? to.x
                to.y = target?.number ?? to.y
            } else if property == .scaleX {
                from.x = standing?.number ?? from.x
                to.x = target?.number ?? to.x
            } else {
                from.y = standing?.number ?? from.y
                to.y = target?.number ?? to.y
            }
            compositorScaleFrom = from
            compositorScaleTo = to
            guard abs(to.x) > 1e-4, abs(to.y) > 1e-4 else { return false }
            let ratioX = from.x / to.x
            let ratioY = from.y / to.y
            if abs(ratioX - 1) < 1e-4 && abs(ratioY - 1) < 1e-4 { return true }
            if isSpring {
                swiftomniui_winui_compositor_spring_scale(handle, ratioX, ratioY, 1, 1, centerX, centerY, damping, durationMs)
            } else {
                swiftomniui_winui_compositor_animate_scale(handle, ratioX, ratioY, 1, 1, centerX, centerY, durationMs, curveCode)
            }
            return true
        case .rotation:
            let fromDeg = standing?.number ?? 0
            let toDeg = target?.number ?? 0
            let deltaDeg = fromDeg - toDeg
            if abs(deltaDeg) < 1e-3 { return true }
            if isSpring {
                swiftomniui_winui_compositor_spring_rotation(handle, deltaDeg, 0, centerX, centerY, damping, durationMs)
            } else {
                swiftomniui_winui_compositor_animate_rotation(handle, deltaDeg, 0, centerX, centerY, durationMs, curveCode)
            }
            return true
        default:
            return false
        }
    }

    func stopCompositorAnimations() {
        hasActiveCompositorAnimation = false
        guard let view, !view.isLayoutOnly else { return }
        swiftomniui_winui_compositor_stop_animations(view.presentationHandle)
    }
}

extension WinUIView: FadingView {}
