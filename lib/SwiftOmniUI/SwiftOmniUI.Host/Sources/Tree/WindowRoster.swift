//
//  WindowRoster.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUICore

/// The windows a tree holds, the same on every host: its window elements in the tree's order, each with the host's
/// controller of it - the one a window the tree keeps had, made for one new, closed for one gone, the last first, so
/// a window closes before the one it belongs to.
/// Design: docs/design/host/tree.md#the-windows-a-tree-holds
@_spi(Host) @MainActor public final class WindowRoster<Controller: AnyObject> {
    private struct Entry {
        weak var element: MountedElement?
        let controller: Controller
    }

    private var entries: [Entry] = []
    private var positions: [ObjectIdentifier: Int] = [:]

    /// No window yet.
    public init() {}

    /// Each window element and its controller, in the tree's order.
    public var windows: [(element: MountedElement, controller: Controller)] {
        entries.compactMap { entry in entry.element.map { ($0, entry.controller) } }
    }

    /// The controllers, in the tree's order of their windows.
    public var controllers: [Controller] {
        entries.map(\.controller)
    }

    /// Stands the roster as `root` holds its windows now: a controller made by `make` for each new window, one
    /// handed to `close` for each window gone, the last first; whether the first window came now.
    @discardableResult
    public func update(
        root: MountedElement?, make: (MountedElement) -> Controller, close: (Controller) -> Void
    ) -> Bool {
        update(windows: root?.windows ?? [], make: make, close: close)
    }

    /// Updates from the ordered windows when the host also needs them for its lifecycle.
    @discardableResult
    public func update(
        windows elements: [MountedElement], make: (MountedElement) -> Controller, close: (Controller) -> Void
    ) -> Bool {
        var nextPositions: [ObjectIdentifier: Int] = [:]
        nextPositions.reserveCapacity(elements.count)
        for (position, element) in elements.enumerated() {
            nextPositions[ObjectIdentifier(element)] = position
        }
        for entry in entries.reversed() {
            if let element = entry.element, nextPositions[ObjectIdentifier(element)] != nil { continue }
            close(entry.controller)
        }

        let first = entries.isEmpty && !elements.isEmpty
        entries = elements.map { element in
            if let position = positions[ObjectIdentifier(element)], entries[position].element === element {
                return entries[position]
            }
            return Entry(element: element, controller: make(element))
        }
        positions = nextPositions
        return first
    }

    /// The controller of the window `element` stands in; nil for none.
    public func controller(of element: MountedElement) -> Controller? {
        guard let window = element.enclosing(type: .windowScene),
              let position = positions[ObjectIdentifier(window)], entries[position].element === window else { return nil }
        return entries[position].controller
    }
}
