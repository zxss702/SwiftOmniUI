//
//  MountedElement+Drawing.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore

/// How an element's view is drawn over where its layout put it, the same on every host.
/// Design: docs/design/host/tree.md#drawn-over-its-place
extension MountedElement {
    /// The properties that move, turn and scale the view where its layout put it.
    public static let transformProperties: Set<Prop> = [
        .translationX, .translationY, .rotation, .rotationX, .rotationY, .scale, .scaleX, .scaleY, .pivotX, .pivotY,
    ]

    /// How the view is moved, turned and scaled: `scale` multiplies both axes on top of `scaleX` and `scaleY`, and
    /// it turns about its middle where the tree says no pivot.
    public var drawingTransform: HostDrawingTransform {
        let tree = self.tree
        let hasMotion = tree?.hasPropertyMotions(on: mount) == true

        if !hasMotion, slot != .none, let arena = tree?.arena {
            let t = arena.transform[Int(slot)]
            if t.isIdentity { return .identity }
            return HostDrawingTransform(
                translationX: t.translationX,
                translationY: t.translationY,
                rotation: t.rotation,
                rotationX: t.rotationX,
                rotationY: t.rotationY,
                scaleX: t.scale * t.scaleX,
                scaleY: t.scale * t.scaleY,
                pivotX: t.pivotX,
                pivotY: t.pivotY)
        }

        @inline(__always)
        func read(_ property: Prop) -> Double? {
            if hasMotion, let presented = tree?.presentedPropertyNumberUnchecked(mount: mount, property: property) {
                return presented
            }
            return properties[property]?.number
        }

        let scale = read(.scale) ?? 1
        let fallbackPivot = hasMotion ? activeTransitionPivot : nil
        return HostDrawingTransform(
            translationX: read(.translationX) ?? 0,
            translationY: read(.translationY) ?? 0,
            rotation: read(.rotation) ?? 0,
            rotationX: read(.rotationX) ?? 0,
            rotationY: read(.rotationY) ?? 0,
            scaleX: scale * (read(.scaleX) ?? 1),
            scaleY: scale * (read(.scaleY) ?? 1),
            pivotX: read(.pivotX) ?? fallbackPivot?.x ?? 0.5,
            pivotY: read(.pivotY) ?? fallbackPivot?.y ?? 0.5)
    }
}
