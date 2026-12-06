// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore

/// A native view whose showing and opacity the host layer's visibility rule moves.
@_spi(Host) @MainActor public protocol FadingView: AnyObject {
    /// Whether the view is shown.
    var isShown: Bool { get }

    /// The opacity the view stands at.
    var opacity: Double { get }

    /// Shows or hides the view.
    func setShown(_ shown: Bool)

    /// Stands the view at `opacity`.
    func setOpacity(_ opacity: Double)
}

/// An element's showing, the same on every host: fading in as it joins a standing layout, and a change of its
/// visibility crossed - out, fading and then hidden; back from where it stands; in from nothing.
/// Design: docs/design/host/animation.md#showing-and-hiding
extension MountedElement {
    /// Whether the element stands shown: as the tree says, or while it fades
    /// out, or while it rides its removal transition.
    public var standsShown: Bool {
        isLeaving || isDeparting || bool(.isVisible) != false
    }

    /// Whether the element fades in as it joins a standing layout: it was described
    /// with a transition, or its view `presentsOpacity` and no state owns it.
    public func fadesIn(presentsOpacity: Bool) -> Bool {
        transition != nil || (presentsOpacity && driven[.opacity] == nil)
    }

    /// Fades the element in on `view` as it joins a layout already standing, under `animation`; an opacity already on its
    /// way keeps its animation.
    public func fadeIn(_ view: some FadingView, under animation: Animation) {
        guard let tree, tree.presentedPropertyValue(mount: mount, property: .opacity) == nil else { return }

        tree.receiveProperty(
            mount: mount, property: .opacity, standing: .number(0), target: resolvedValue(.opacity) ?? .number(1),
            animation: animation)
        view.setOpacity(value(.opacity)?.number ?? 1)
    }

    /// Crosses a change of visibility on `view`, already shown, under the element's own animation or the application's:
    /// hidden, it fades out and then hides, and `closed` lets its layout close over it; shown again as it fades, it
    /// comes back from where it stands; shown from nothing, it fades in. Where nothing moves, nothing crosses.
    public func crossVisibility<View: FadingView>(_ view: View, closed: @escaping () -> Void) {
        guard let tree else { return }

        let law = tree.layoutMotion.law(of: animation)
        let opacity = resolvedValue(.opacity) ?? .number(1)
        if value(.isVisible)?.bool == false {
            guard view.isShown, !isLeaving, let law else { return }
            isLeaving = true
            let started = tree.receiveProperty(
                mount: mount, property: .opacity, standing: .number(view.opacity), target: .number(0), animation: law,
                landed: { [weak self, weak view] in
                    guard let self, let view else { return }
                    self.crossed(view, closed: closed)
                })
            if !started { isLeaving = false }
        } else if isLeaving {
            isLeaving = false
            tree.receiveProperty(
                mount: mount, property: .opacity, standing: .number(view.opacity), target: opacity, animation: law)
        } else if !view.isShown, let law {
            tree.receiveProperty(mount: mount, property: .opacity, standing: .number(0), target: opacity, animation: law)
            view.setOpacity(value(.opacity)?.number ?? 1)
        }
    }

    /// The fade out ended, landed or cut short: the view goes, and its layout closes over it.
    private func crossed(_ view: some FadingView, closed: () -> Void) {
        guard isLeaving else { return }

        isLeaving = false
        view.setShown(standsShown)
        view.setOpacity(value(.opacity)?.number ?? 1)
        closed()
    }
}

// MARK: - Transitions

extension MountedElement {
    /// The transition the element was described with; nil for none.
    public var transition: AnyTransition? {
        if !transitionDecoded {
            cachedTransition = resolvedValue(.transition).flatMap(AnyTransition.init(propValue:))
            transitionDecoded = true
        }
        return cachedTransition
    }

    /// When a container's (or its enclosing `.frame(width:/height:)` wrapper's)
    /// stated width or height is animating (e.g. a `GeometryReader` with
    /// `.frame(width: expanded ? 304 : 24)`), a transitioning child is laid out
    /// at the destination extent rather than crushed through every intermediate
    /// width while its transition slides in.
    public func transitionDestinationBounds(in bounds: Rect) -> Rect {
        guard let tree else { return bounds }
        var width = bounds.width
        var height = bounds.height
        var foundWidth = false
        var foundHeight = false
        var current: MountedElement? = self
        while let element = current, (!foundWidth || !foundHeight) {
            if tree.hasPropertyMotions(on: element.mount) {
                if !foundWidth,
                   tree.presentedPropertyValue(mount: element.mount, property: .width) != nil,
                   let target = element.resolvedValue(.width)?.number, target.isFinite, target >= 0 {
                    width = target
                    foundWidth = true
                }
                if !foundHeight,
                   tree.presentedPropertyValue(mount: element.mount, property: .height) != nil,
                   let target = element.resolvedValue(.height)?.number, target.isFinite, target >= 0 {
                    height = target
                    foundHeight = true
                }
            }
            guard let parent = element.parent,
                  parent.type != .scrollView, parent.type != .list,
                  !NodeType.pageTypes.contains(parent.type) else { break }
            // Only climb through single-content wrappers (e.g. `.frame(width:)`).
            let contentChildren = parent.children.reduce(0) { count, child in
                count + (!child.isDeparting && child.bool(.isLayoutDecoration) != true ? 1 : 0)
            }
            guard contentChildren == 1 else { break }
            current = parent
        }
        return Rect(x: bounds.x, y: bounds.y, width: width, height: height)
    }

    /// Whether this element is a `GeometryReader` (or a single-content wrapper
    /// around one) whose active child carries a `.transition(...)`. When such a
    /// reader expands its own frame, arriving immediately at the expanded extent
    /// avoids clipping the sliding child and avoids per-frame reader rebuilds.
    public var wrapsTransitioningGeometryReader: Bool {
        var current: MountedElement? = self
        while let element = current {
            if element.isGeometryReader {
                return element.children.contains { !$0.isDeparting && $0.transition != nil }
            }
            guard element.type != .scrollView, element.type != .list,
                  !NodeType.pageTypes.contains(element.type) else { return false }
            var next: MountedElement?
            for child in element.children where !child.isDeparting && child.bool(.isLayoutDecoration) != true {
                if next != nil { return false }
                next = child
            }
            current = next
        }
        return false
    }

    /// Whether the element carries an authored or driven pivot/rotation that a transition pivot must interpolate against.
    private var hasExplicitPivotOrRotation: Bool {
        properties[.pivotX] != nil || properties[.pivotY] != nil || properties[.rotation] != nil
            || driven[.pivotX] != nil || driven[.pivotY] != nil || driven[.rotation] != nil
    }

    /// Fades the element in as it joins a layout already standing - the
    /// transition it was described with where it has one, the plain opacity
    /// crossing where it has not; `room` is the place the layout gave it, which
    /// a `move` measures its slide by.
    public func fadeIn(_ view: some FadingView, room: Rect? = nil, under animation: Animation) {
        guard let transition else { fadeIn(view, under: animation); return }
        guard let tree else { return }

        let law = transition.animation ?? animation
        let holdPivot = !hasExplicitPivotOrRotation && transition.insertion.pivot != nil
        activeTransitionPivot = holdPivot ? transition.insertion.pivot : nil
        let components = phaseValues(transition.insertion, room: room, includePivot: !holdPivot)
        let hadMotions = tree.hasPropertyMotions(on: mount)
        var initialFrameProperties: Set<Prop> = []
        for (property, standing) in components {
            let target = resolvedValue(property) ?? resting(of: property)
            if !hadMotions, standing == target, properties[property] == nil { continue }
            _ = tree.receiveProperty(
                mount: mount, property: property, standing: standing,
                target: target, animation: law)
            initialFrameProperties.insert(property)
        }
        if holdPivot, !initialFrameProperties.isEmpty {
            initialFrameProperties.insert(.pivotX)
            initialFrameProperties.insert(.pivotY)
        }
        // Layout can snapshot a newly placed view before the next clock tick.
        // Commit the complete insertion drawing now, rather than briefly
        // showing the authored identity and then jumping to the phase's start.
        if !initialFrameProperties.isEmpty {
            ProgramWrite.perform { native.presentFrame(initialFrameProperties) }
        }
    }

    /// Begins a removal that keeps this element mounted: where the platform plays it (a native navigation
    /// slide, taken at `beginNativeDeparture`) or where one is described and anything animates. The element
    /// stays mounted and shown while it goes, and `leave()`s itself - `closed` lets the parent drop its view -
    /// as the platform's slide lands or the last component of the described one does.
    /// Answers whether it goes by being kept (else it should leave at once).
    ///
    /// `room` is the place its view last stood at, which a `move` measures by.
    public func depart(room: Rect?, under placement: HostLayoutMotion? = nil, closed: @escaping () -> Void) -> Bool {
        guard !isDeparting, let tree else { return false }
        // The platform may play this removal itself - a native navigation slide that keeps the leaving
        // view through. Where it takes it, the element only stands mounted here: the slide starts in the
        // parent's arrange and its `finished` lands it, closing the seat and leaving then. The serial ties
        // the callback to this departure, so one a patch rode back touches nothing.
        let nativeSerial = departureSerial + 1
        if native.beginNativeDeparture({ [weak self] in
            guard let self, self.isDeparting, self.departureSerial == nativeSerial else { return }
            self.isDeparting = false
            self.native.departureChanged()
            closed()
            self.leave()
        }) {
            isDeparting = true
            departureSerial = nativeSerial
            native.departureChanged()
            return true
        }
        guard let transition else { return false }
        let holdPivot = !hasExplicitPivotOrRotation && transition.removal.pivot != nil
        let components = phaseValues(transition.removal, room: room, includePivot: !holdPivot)
        guard !components.isEmpty,
              let law = transition.animation ?? tree.layoutMotion.law(of: placement ?? animation)
        else { return false }

        activeTransitionPivot = holdPivot ? transition.removal.pivot : nil
        isDeparting = true
        native.departureChanged()
        departureSerial += 1
        let serial = departureSerial
        var pending = components.count
        for (property, target) in components {
            let started = tree.receiveProperty(
                mount: mount, property: property,
                standing: value(property) ?? resting(of: property),
                target: target, animation: law, retainingTarget: true) { [weak self] in
                    pending -= 1
                    // A departure a patch turned around - or another since -
                    // lands its components anyway; only this one's last lets
                    // the element go.
                    guard pending == 0, let self,
                          self.isDeparting, self.departureSerial == serial
                    else { return }
                    // Drop the native child while its removal presentation
                    // and departing status still stand. Cleanup must not let
                    // an attached view fall back to its authored identity.
                    closed()
                    self.leave()
                }
            if !started { pending -= 1 }
        }
        if pending == 0 {
            activeTransitionPivot = nil
            isDeparting = false
            native.departureChanged()
            return false
        }
        return true
    }

    /// A departure reversed mid-flight: a patch described the element again. A slide the platform owned is
    /// dropped where it stands; each component of a described one rides back to the value the tree says.
    func revive() {
        guard isDeparting else { return }
        isDeparting = false
        native.cancelNativeDeparture()
        guard let tree else { return }
        native.departureChanged()
        guard let transition else { return }
        let holdPivot = !hasExplicitPivotOrRotation && transition.removal.pivot != nil
        let law = transition.animation ?? tree.layoutMotion.law(of: animation) ?? .standard
        for (property, _) in phaseValues(transition.removal, room: nil, includePivot: !holdPivot) {
            _ = tree.receiveProperty(
                mount: mount, property: property, standing: value(property),
                target: resolvedValue(property) ?? resting(of: property), animation: law)
        }
    }

    /// The values a phase's components stand at, by property - a component the
    /// element already drives stays the state's.
    private func phaseValues(_ phase: AnyTransition.Phase, room: Rect?, includePivot: Bool) -> [(Prop, HostValue)] {
        var values: [(Prop, HostValue)] = []
        values.reserveCapacity(6)
        var offset = phase.offset ?? Point(0, 0)
        if let move = phase.move {
            let across = room?.width ?? 0, down = room?.height ?? 0
            switch move {
            case .leading: offset = Point(offset.x - across, offset.y)
            case .trailing: offset = Point(offset.x + across, offset.y)
            case .top: offset = Point(offset.x, offset.y - down)
            case .bottom: offset = Point(offset.x, offset.y + down)
            }
        }

        if let opacity = phase.opacity, driven[.opacity] == nil {
            values.append((.opacity, .number(opacity)))
        }
        if phase.offset != nil || phase.move != nil {
            if driven[.translationX] == nil { values.append((.translationX, .number(offset.x))) }
            if driven[.translationY] == nil { values.append((.translationY, .number(offset.y))) }
        }
        if let scaleX = phase.scaleX, driven[.scaleX] == nil { values.append((.scaleX, .number(scaleX))) }
        if let scaleY = phase.scaleY, driven[.scaleY] == nil { values.append((.scaleY, .number(scaleY))) }
        if let rotation = phase.rotation, driven[.rotation] == nil { values.append((.rotation, .number(rotation))) }
        if let rotationX = phase.rotationX, driven[.rotationX] == nil { values.append((.rotationX, .number(rotationX))) }
        if let rotationY = phase.rotationY, driven[.rotationY] == nil { values.append((.rotationY, .number(rotationY))) }
        if includePivot, let pivot = phase.pivot {
            if driven[.pivotX] == nil { values.append((.pivotX, .number(pivot.x))) }
            if driven[.pivotY] == nil { values.append((.pivotY, .number(pivot.y))) }
        }
        if let blur = phase.blur, driven[.blur] == nil { values.append((.blur, .number(blur))) }
        // A transition only waits for components the native half presents.
        // Unsupported effects must not run an invisible animation or keep a
        // departed branch alive after its visible components finished.
        return values.filter { native.animates($0.0) }
    }

    /// The value a transition property rests at where the element says none.
    private func resting(of property: Prop) -> HostValue {
        switch property {
        case .opacity, .scaleX, .scaleY: .number(1)
        case .pivotX, .pivotY: .number(0.5)
        default: .number(0)
        }
    }
}
