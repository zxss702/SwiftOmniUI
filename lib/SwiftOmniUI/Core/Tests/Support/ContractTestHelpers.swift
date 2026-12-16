// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// Test-only helpers for exercising low-level Node/Contract/Driven-state plumbing
// in SwiftOmniUITests without exposing non-SwiftUI modifiers on the public View API.

@_spi(Host) @testable import SwiftOmniUICore

extension Text {
    init(_ text: Binding<String>) {
        self = Text(text.wrappedValue)
    }

    func text(_ state: Binding<String>) -> Text {
        setValue(TextElementContract.text, state.wrappedValue)
    }
}

extension Button {
    init(_ text: Binding<String>) {
        self = Button(text.wrappedValue)
    }

    func text(_ state: Binding<String>) -> Button {
        setValue(TextElementContract.text, state.wrappedValue)
    }
}

extension View {
    func opacity(_ state: Binding<Double>) -> ModifiedContent {
        revised { $0.write(VisualElementContract.opacity, state.wrappedValue) }
    }

    func frame(width: Binding<Double>) -> ModifiedContent {
        revised { $0.write(VisualElementContract.width, width.wrappedValue) }
    }

    func frame(height: Binding<Double>) -> ModifiedContent {
        revised { $0.write(VisualElementContract.height, height.wrappedValue) }
    }

    func offset(x: Binding<Double>? = nil, y: Binding<Double>? = nil) -> ModifiedContent {
        revised {
            if let x { $0.write(VisualElementContract.translationX, x.wrappedValue) }
            if let y { $0.write(VisualElementContract.translationY, y.wrappedValue) }
        }
    }

    func scaleEffect(_ state: Binding<Double>) -> ModifiedContent {
        revised { $0.write(VisualElementContract.scale, state.wrappedValue) }
    }

    func rotationEffect(_ state: Binding<Double>) -> ModifiedContent {
        revised { $0.props[VisualElementContract.rotation.token] = state.wrappedValue.propValue }
    }

    func background(_ state: Binding<Color>) -> ModifiedContent {
        revised { $0.props[VisualElementContract.background.token] = state.wrappedValue.propValue }
    }

    func zIndex(_ state: Binding<Double>) -> ModifiedContent {
        revised { $0.write(VisualElementContract.zIndex, state.wrappedValue) }
    }

    func hidden(_ state: Binding<Bool>) -> ModifiedContent {
        revised { $0.write(VisualElementContract.isVisible, !state.wrappedValue) }
    }

    func disabled(_ state: Binding<Bool>) -> ModifiedContent {
        disabled(state.wrappedValue)
    }

    func isFocused(_ binding: Binding<Bool>) -> ModifiedContent {
        focused(binding)
    }
}

extension VisualElement {
    func opacity(_ state: Binding<Double>) -> Modified {
        setValue(VisualElementContract.opacity, state.wrappedValue)
    }

    func background(_ state: Binding<Color>) -> Modified {
        setValue(VisualElementContract.background.token, state.wrappedValue.propValue)
    }

    func frame(width: Binding<Double>) -> Modified {
        setValue(VisualElementContract.width, width.wrappedValue)
    }

    func frame(height: Binding<Double>) -> Modified {
        setValue(VisualElementContract.height, height.wrappedValue)
    }

    func offset(x: Binding<Double>? = nil, y: Binding<Double>? = nil) -> Modified {
        var copy = self
        if let x { copy = copy.setValue(VisualElementContract.translationX, x.wrappedValue) as! Self }
        if let y { copy = copy.setValue(VisualElementContract.translationY, y.wrappedValue) as! Self }
        return copy as! Modified
    }

    func scaleEffect(_ state: Binding<Double>) -> Modified {
        setValue(VisualElementContract.scale, state.wrappedValue)
    }

    func rotationEffect(_ state: Binding<Double>) -> Modified {
        setValue(VisualElementContract.rotation.token, state.wrappedValue.propValue)
    }

    func zIndex(_ state: Binding<Double>) -> Modified {
        setValue(VisualElementContract.zIndex, state.wrappedValue)
    }

    func hidden(_ state: Binding<Bool>) -> Modified {
        setValue(VisualElementContract.isVisible, !state.wrappedValue)
    }

    func disabled(_ state: Binding<Bool>) -> Modified {
        disabled(state.wrappedValue)
    }
}

extension NavigationStack {
    func barForegroundColor(_ value: Color) -> NavigationStack {
        setValue(NavigationStackContract.barForegroundColor, value)
    }
}

extension TitleBar {
    func subtitle(_ value: String) -> Modified { setValue(TitleBarContract.subtitle, value) }
    func barForegroundColor(_ value: Color) -> Modified { setValue(TitleBarContract.barForegroundColor, value) }
}

extension TitleBar {
    func leadingContent(@ViewBuilder _ content: () -> any View) -> Self {
        testSlot(LeadingContentContract.self, content())
    }

    func trailingContent(@ViewBuilder _ content: () -> any View) -> Self {
        testSlot(TrailingContentContract.self, content())
    }

    private func testSlot<Slot: ElementContract>(_ slot: Slot.Type, _ views: any View) -> Self {
        var copy = self
        copy.node.children.removeAll { $0.type == Slot.nodeType }
        let menus = copy.node.children.filter { $0.type == .contextMenu }
        copy.node.children.removeAll { $0.type == .contextMenu }
        let roots = views.node.asChildren
        if let first = roots.first {
            copy.node.children.append(Node(contract: slot, children: [first]))
        }
        copy.node.children.append(contentsOf: menus)
        return copy
    }
}

extension View {
    func onSwiped(
        direction: SwipeDirection = .all,
        threshold: Double? = nil,
        _ handler: @escaping ValueEventHandler<SwipeDirection>
    ) -> ModifiedContent {
        revised {
            $0.write(ViewContract.swipeDirection, direction)
            $0.describe(ViewContract.swipeThreshold, threshold)
            $0.addHandler(ViewContract.swiped.token) {
                if let direction = SwipeDirection(EventBuffer.current.value()) {
                    try await handler(direction)
                }
            }
        }
    }

    func onPinchUpdated(_ handler: @escaping ValueEventHandler<PinchUpdate>) -> ModifiedContent {
        hearing(ViewContract.pinchUpdated) { phase, scale, origin in
            try await handler(PinchUpdate(phase: phase, scale: scale, scaleOrigin: origin))
        }
    }

    func onPointerEntered(_ handler: @escaping EventHandler) -> ModifiedContent {
        hearing(ViewContract.pointerEntered, handler)
    }

    func onPointerExited(_ handler: @escaping EventHandler) -> ModifiedContent {
        hearing(ViewContract.pointerExited, handler)
    }

    func onPointerMoved(_ handler: @escaping ValueEventHandler<Point>) -> ModifiedContent {
        hearing(ViewContract.pointerMoved) { point in
            if let point { try await handler(point) }
        }
    }

    func onPointerPressed(_ handler: @escaping ValueEventHandler<Point>) -> ModifiedContent {
        hearing(ViewContract.pointerPressed) { point in
            if let point { try await handler(point) }
        }
    }

    func onPointerReleased(_ handler: @escaping ValueEventHandler<Point>) -> ModifiedContent {
        hearing(ViewContract.pointerReleased) { point in
            if let point { try await handler(point) }
        }
    }

    func onDropCompleted(_ handler: @escaping EventHandler) -> ModifiedContent {
        hearing(ViewContract.dropCompleted, handler)
    }

    func onDragOver(_ handler: @escaping EventHandler) -> ModifiedContent {
        hearing(ViewContract.dragOver, handler)
    }

    func onDragLeave(_ handler: @escaping EventHandler) -> ModifiedContent {
        hearing(ViewContract.dragLeave, handler)
    }
}

extension VisualElement {
    func transformEffect(_ transform: ViewTransform) -> Modified {
        modified {
            $0.write(VisualElementContract.translationX, transform.x)
            $0.write(VisualElementContract.translationY, transform.y)
            $0.write(VisualElementContract.rotation, Angle(degrees: transform.rotation))
            $0.write(VisualElementContract.scaleX, transform.width)
            $0.write(VisualElementContract.scaleY, transform.height)
        }
    }
}

extension View {
    @_disfavoredOverload
    func transformEffect(_ transform: ViewTransform) -> ModifiedContent {
        revised {
            $0.write(VisualElementContract.translationX, transform.x)
            $0.write(VisualElementContract.translationY, transform.y)
            $0.write(VisualElementContract.rotation, Angle(degrees: transform.rotation))
            $0.write(VisualElementContract.scaleX, transform.width)
            $0.write(VisualElementContract.scaleY, transform.height)
        }
    }
}
