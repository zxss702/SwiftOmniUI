//
//  UserChange.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore

/// What the user does to an element's native control, carried into the runtime alike on every host.
/// Design: docs/design/host/runtime.md#a-users-change
extension MountedElement {
    /// Logical ancestry also covers menus and safe bars reparented into native
    /// chrome. A stale native activation must not escape the disabled scope.
    public var isEnabled: Bool {
        var next: MountedElement? = self
        while let element = next {
            if element.value(.isEnabled)?.bool == false { return false }
            next = element.parent
        }
        return true
    }

    /// An event the control raised, with what it carries, to the handler the tree listens with.
    public func send(_ event: Event, _ values: [HostValue], in runtime: HostRuntime) {
        if event == .clicked || event == .submitted || event == .itemActivated
            || event == .pinClicked || event == .pinDetailsClicked || event == .pressed
            || event == .copyRequested || event == .selectAllRequested || event == .dragScrolled
            || event == .tapGesture || event == .swiped || event == .panUpdated || event == .pinchUpdated {
            guard isEnabled else { return }
        }
        guard let handler = handler(event) else { return }
        runtime.dispatch(handler, payload: values)
    }

    /// A value the user changed: dispatches its event with the new value. What the program writes reports nothing.
    public func reportUserChange(
        _ property: Prop, _ event: Event, _ value: HostValue, in runtime: HostRuntime,
        turningOff _: (MountedElement) -> Void = { _ in }
    ) {
        guard !ProgramWrite.isWriting, isEnabled else { return }
        guard let handler = handler(event) else { return }
        runtime.dispatch(handler, payload: [value])
    }

    /// The user moved the scroller from `old` to `new`, as the display's frame saw it: dispatches the scroll events
    /// as one user's transaction.
    public func reportScrolled(from old: Point, to new: Point, in runtime: HostRuntime) {
        runtime.performUserTransaction {
            if old.x != new.x, let handler = handler(.scrollXChanged) {
                runtime.dispatch(handler, payload: [.number(new.x)])
            }
            if old.y != new.y, let handler = handler(.scrollYChanged) {
                runtime.dispatch(handler, payload: [.number(new.y)])
            }
        }
    }
}
