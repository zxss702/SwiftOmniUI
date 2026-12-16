//
//  MountedElement+Gestures.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore

/// What the user does to an element's view with a finger, a pen or the mouse, as the element's events - the same
/// on every host.
/// Design: docs/design/host/runtime.md#what-the-user-does-with-a-finger
extension MountedElement {
    /// What the element's handlers and channels ask to hear: taps, the pointer, a press dragged, a pinch. A pan asks
    /// for a press dragged by one pointer; one asking for more is not recognized. Scroll is heard independently.
    public var hearing: Hearing {
        var hearing: Hearing = []
        if handler(.tapGesture) != nil { hearing.insert(.taps) }
        if Self.pointerEvents.contains(where: { handler($0) != nil }) { hearing.insert(.pointer) }
        let drags = handler(.panUpdated) != nil || handler(.swiped) != nil
        if drags, (number(.panTouchCount) ?? 1) == 1 { hearing.insert(.drags) }
        if handler(.pinchUpdated) != nil { hearing.insert(.pinches) }
        if handler(.scrollDelta) != nil { hearing.insert(.scroll) }
        return hearing
    }

    /// The user's input the view heard, as the element's events: a tap each time a run reaches the count asked
    /// for - at once for a press assistive technology made; the pointer where it is; a press dragged, a swipe as it
    /// ends far enough; a pinch's step.
    public func hear(_ input: HeardInput, in runtime: HostRuntime) {
        if case .pointer(.pointerExited, _) = input {
            // Clear a hover that began before the scope became disabled.
        } else if !isEnabled { return }
        switch input {
        case .tap(let run):
            let count = max(1, Int(number(.tapCount) ?? 1))
            if run == 0 || run % count == 0 { send(.tapGesture, [.number(Double(run))], in: runtime) }
        case .pointer(let event, let point):
            let said: [HostValue] = event == .pointerEntered || event == .pointerExited ? [] : [.numbers([point.x, point.y])]
            send(event, said, in: runtime)
        case .scroll(let delta):
            send(.scrollDelta, [.numbers([delta.x, delta.y])], in: runtime)
        case .drag(let phase, let x, let y, let at, let from):
            dragged(phase, x: x, y: y, at: at, from: from, in: runtime)
        case .pinch(let phase, let scale, let at):
            send(.pinchUpdated, [.enumeration(phase.rawValue), .number(scale), .numbers([at.x, at.y])], in: runtime)
        }
    }

    private static let pointerEvents: [Event] = [
        .pointerEntered, .pointerExited, .pointerMoved, .pointerPressed, .pointerReleased,
    ]

    /// A press dragged says so in one of the user's transactions; ended, it is a swipe where it went far enough.
    private func dragged(_ phase: GesturePhase, x: Double, y: Double, at: Point, from: Point, in runtime: HostRuntime) {
        runtime.performUserTransaction {
            send(
                .panUpdated,
                [
                    .enumeration(phase.rawValue), .number(x), .number(y),
                    .numbers([from.x, from.y]), .numbers([at.x, at.y]),
                ],
                in: runtime)
        }

        guard phase == .completed, handler(.swiped) != nil else { return }
        let listening = SwipeDirection(rawValue: value(.swipeDirection)?.enumeration ?? SwipeDirection.all.rawValue)
        if let direction = SwipeDirection.swiped(x: x, y: y, listening: listening, threshold: number(.swipeThreshold) ?? 40) {
            send(.swiped, [.enumeration(direction.rawValue)], in: runtime)
        }
    }
}
