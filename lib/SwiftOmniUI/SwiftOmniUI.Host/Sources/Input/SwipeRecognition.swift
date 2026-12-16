//
//  SwipeRecognition.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

// A swipe told from a press that moved: one rule for every host that hears
// the press itself.
// Design: docs/design/host/runtime.md#a-swipe

@_spi(Host)
extension SwipeDirection {
    /// The one direction a press that moved by (`x`, `y`) went - right and down positive - along the axis it moved
    /// most, where that movement reaches `threshold` and `listening` holds the direction; nil for no swipe.
    public static func swiped(x: Double, y: Double, listening: SwipeDirection, threshold: Double) -> SwipeDirection? {
        let across = abs(x) >= abs(y)
        let distance = across ? abs(x) : abs(y)
        guard distance > 0, distance >= max(0, threshold) else { return nil }

        let direction: SwipeDirection = across ? (x > 0 ? .right : .left) : (y < 0 ? .up : .down)
        return listening.contains(direction) ? direction : nil
    }
}
