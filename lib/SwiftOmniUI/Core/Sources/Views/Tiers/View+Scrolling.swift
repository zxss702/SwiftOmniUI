//
//  View+Scrolling.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/4.
//

extension View {
    /// Reports the public scroll ID at a lazy vertical stack leading edge.
    /// Inter-item spacing belongs to the preceding item. An empty stack reports nil.
    public func onLazyScrollPositionChange(_ action: @escaping (String?) -> Void) -> ModifiedContent {
        hearing(LazyVStackContract.leadingItemChanged) { identities in
            action(identities.first)
        }
    }

    /// Reports the public scroll IDs currently intersecting a lazy vertical stack's
    /// safe visible viewport, ordered from leading to trailing edge.
    public func onLazyVisibleItemsChange(_ action: @escaping ([String]) -> Void) -> ModifiedContent {
        hearing(LazyVStackContract.visibleItemsChanged) { identities in
            action(identities)
        }
    }

    /// Positions the scroll view by an edge, a content offset, or a child ID.
    public func scrollPosition(_ position: Binding<ScrollPosition>, anchor: UnitPoint? = nil) -> ModifiedContent {
        ModifiedContent(node: PositionedScroll(content: ModifiedContent(node: node),
                                                position: position, anchor: anchor).node)
    }

    /// Whether a scroll view inside answers the hand - a scroller that takes
    /// none hands its gesture to whatever lies under it:
    ///
    ///     ScrollView(.horizontal) { … }
    ///         .scrollDisabled(true)
    ///
    /// - Parameter disabled: `true` to leave it where it stands.
    public func scrollDisabled(_ disabled: Bool) -> ModifiedContent {
        revised { $0.writeInherited(ScrollViewContract.isScrollDisabled, disabled) }
    }

    /// Whether a scroll view inside springs back past its content's end:
    ///
    ///     ScrollView { … }.scrollBounceBehavior(.basedOnSize)
    ///
    /// - Parameter behavior: `.automatic`, `.always`, or `.basedOnSize`.
    public func scrollBounceBehavior(_ behavior: ScrollBounceBehavior) -> ModifiedContent {
        revised { $0.writeInherited(ScrollViewContract.scrollBounceBehavior, behavior) }
    }

    /// Whether a scroll view inside springs back past its content's end,
    /// along the named axes - the full SwiftUI spelling:
    ///
    ///     ScrollView(.horizontal) { … }.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    ///
    /// - Parameters:
    ///   - behavior: `.automatic`, `.always`, or `.basedOnSize`.
    ///   - axes: which ways the spring answers - both when unsaid.
    public func scrollBounceBehavior(
        _ behavior: ScrollBounceBehavior,
        axes: Axis.Set = [.vertical, .horizontal]
    ) -> ModifiedContent {
        revised {
            $0.writeInherited(ScrollViewContract.scrollBounceBehavior, behavior)
            $0.writeInherited(ScrollViewContract.scrollBounceAxes, axes)
        }
    }

    /// Whether a scroll view inside cuts its content at its own edges -
    /// `true` lets a shadow or a bleed draw outside them:
    ///
    ///     ScrollView { … }.scrollClipDisabled()
    ///
    /// - Parameter disabled: `true` to draw past the edges.
    public func scrollClipDisabled(_ disabled: Bool = true) -> ModifiedContent {
        revised { $0.writeInherited(LayoutContract.clipsContent, !disabled) }
    }

    /// Whether the platform's own canvas shows behind a scrollable view's
    /// content - a list's or an editor's:
    ///
    ///     List(rows) { … }.scrollContentBackground(.hidden)
    ///
    /// - Parameter visibility: `.hidden` for the content alone, or the
    ///   platform's own.
    public func scrollContentBackground(_ visibility: Visibility) -> ModifiedContent {
        revised { $0.writeInherited(ScrollContentElementContract.scrollContentBackground, visibility) }
    }

    /// Marks a layout's children as the targets a scroller settles on:
    ///
    ///     LazyVStack { … }.scrollTargetLayout()
    ///
    /// - Parameter isEnabled: `false` to unmark it.
    public func scrollTargetLayout(_ isEnabled: Bool = true) -> ModifiedContent {
        revised { $0.writeInherited(LayoutContract.scrollTargetLayout, isEnabled) }
    }

    /// How a scroll view inside settles when the hand leaves it - on a
    /// target's edge, or one page at a time:
    ///
    ///     ScrollView { … }.scrollTargetBehavior(.viewAligned(anchor: .bottom))
    ///
    /// - Parameter behavior: `.viewAligned(anchor:)` or `.paging`.
    public func scrollTargetBehavior(_ behavior: ScrollTargetBehavior) -> ModifiedContent {
        revised { $0.writeInherited(ScrollViewContract.scrollTargetBehavior, behavior) }
    }

    /// Whether the bars of a scroll view inside are drawn - the SwiftUI
    /// spelling, reaching every scroller below:
    ///
    ///     List { … }.scrollIndicators(.hidden)
    ///
    /// - Parameters:
    ///   - visibility: `.visible`, `.hidden`, or `.automatic`.
    ///   - axes: `.vertical`, `.horizontal`, or both when unsaid.
    @_disfavoredOverload
    public func scrollIndicators(
        _ visibility: ScrollIndicatorVisibility,
        axes: Axis.Set = .all
    ) -> ModifiedContent {
        revised {
            if axes.contains(.vertical) {
                $0.writeInherited(ScrollViewContract.verticalScrollIndicators, visibility)
            }
            if axes.contains(.horizontal) {
                $0.writeInherited(ScrollViewContract.horizontalScrollIndicators, visibility)
            }
        }
    }

    /// On Windows, shares the toolbar blur, tint and separator with an
    /// adjacent independent scroll view in the same column.
    public func toolbarBackgroundPartitionDisabled(_ disabled: Bool = true) -> ModifiedContent {
        revised { $0.writeInherited(ScrollViewContract.toolbarBackgroundPartitionDisabled, disabled) }
    }

    /// Where a scroll view inside rests before anything is written - a chat
    /// pinned to its end:
    ///
    ///     ScrollView { … }.defaultScrollAnchor(.bottom)
    ///
    /// - Parameter anchor: the fraction across and down the content and the
    ///   room it rests at.
    public func defaultScrollAnchor(_ anchor: UnitPoint) -> ModifiedContent {
        revised { $0.writeInherited(ScrollViewContract.defaultScrollAnchor, anchor) }
    }

    /// Adds room to the safe region passed to this view's content.
    ///
    ///     TextEditor(text: $body).safeAreaPadding(.vertical, 12)
    ///
    /// - Parameters:
    ///   - edges: the edges it stands clear by, `.all` for each.
    ///   - amount: how far, the library's default for `nil`.
    public func safeAreaPadding(_ edges: Edge.Set = .all, _ amount: Double? = nil) -> ModifiedContent {
        let inset = amount ?? libraryDefaultPadding
        var insets = EdgeInsets(0, 0, 0, 0)
        if edges.contains(.leading) { insets.left = inset }
        if edges.contains(.top) { insets.top = inset }
        if edges.contains(.trailing) { insets.right = inset }
        if edges.contains(.bottom) { insets.bottom = inset }
        return revised { node in
            node = node.mappingLayoutLeaves {
                $0.wrapPaddedFrame()
                $0.props[.safeAreaPadding] = insets.propValue
            }
        }
    }

    /// Adds the supplied room to the safe region passed to this view's content.
    public func safeAreaPadding(_ insets: EdgeInsets) -> ModifiedContent {
        revised { node in
            node = node.mappingLayoutLeaves {
                $0.wrapPaddedFrame()
                $0.props[.safeAreaPadding] = insets.propValue
            }
        }
    }

    /// Scrolls so the child `.id` names stands at `anchor`, every time `id`
    /// moves - a write of the binding scrolls the scroll view this sits on:
    ///
    ///     ScrollView {
    ///         LazyVStack { … .id(row.id) }
    ///     }
    ///     .scrollPosition(id: $position, anchor: .top)
    ///
    /// the SwiftUI spelling; reading the position the host scrolled to is not
    /// reported yet - the binding is written from, not into.
    ///
    /// - Parameters:
    ///   - id: what `.id(_:)` on the child names; `nil` scrolls nowhere.
    ///   - anchor: where on the child it stands - `nil` moves only to make it
    ///     wholly visible.
    public func scrollPosition<Id: Hashable>(
        id: Binding<Id?>, anchor: UnitPoint? = nil
    ) -> ModifiedContent {
        let aim = Aim(ScrollView.self)
        return revised { $0.aim = aim.box }
            .onChange(of: id.wrappedValue) { _, newID in
                guard let newID else { return }
                let name = String(describing: newID)
                let (x, y) = (anchor?.x, anchor?.y)
                Task { try? await aim.call(ScrollViewContract.scrollToDescendant, name, x, y) }
            }
    }

    /// Runs `action` with a value computed from the enclosed scroll view's
    /// geometry when that value changes.
    public func onScrollGeometryChange<T: Equatable>(
        for type: T.Type,
        of transform: @escaping (ScrollGeometry) -> T,
        action: @escaping (_ oldValue: T, _ newValue: T) -> Void
    ) -> ModifiedContent {
        revised { node in
            func attach(_ node: inout Node) {
                node.materialize()
                if node.type == ScrollViewContract.nodeType || node.type == .composed {
                    node.addHandler(.scrollGeometryChanged) {
                        guard let numbers = MemberValues.carried(
                            EventBuffer.current, by: "scrollGeometryChanged", as: [Double].self)
                        else { return }
                        let previous: ScrollGeometry
                        let current: ScrollGeometry
                        if numbers.count == 20,
                           let oldGeometry = ScrollGeometry(numbers: Array(numbers[0..<10])),
                           let newGeometry = ScrollGeometry(numbers: Array(numbers[10..<20])) {
                            previous = oldGeometry
                            current = newGeometry
                        } else if let newGeometry = ScrollGeometry(numbers: numbers) {
                            previous = ScrollGeometry()
                            current = newGeometry
                        } else {
                            return
                        }
                        let oldValue = transform(previous)
                        let newValue = transform(current)
                        guard oldValue != newValue else { return }
                        action(oldValue, newValue)
                    }
                    return
                }
                for index in node.children.indices { attach(&node.children[index]) }
            }
            attach(&node)
        }
    }

    /// Runs `action` when the enclosed scroll view's interaction phase changes.
    public func onScrollPhaseChange(
        _ action: @escaping (_ oldPhase: ScrollPhase, _ newPhase: ScrollPhase) -> Void
    ) -> ModifiedContent {
        onScrollPhaseChange { oldPhase, newPhase, _ in
            action(oldPhase, newPhase)
        }
    }

    /// Runs `action` with scroll geometry context when the enclosed scroll view's
    /// interaction phase changes.
    public func onScrollPhaseChange(
        _ action: @escaping (_ oldPhase: ScrollPhase, _ newPhase: ScrollPhase, _ context: ScrollPhaseChangeContext) -> Void
    ) -> ModifiedContent {
        ModifiedContent(node: ScrollPhaseObservation(base: self, action: action).node)
    }
}

/// Keep the active phase and last geometry when a mounted scroller updates its handlers.
private struct ScrollPhaseObservation<Base: View>: View {
    @State private var box = ScrollPhaseBox()
    let base: Base
    let action: (ScrollPhase, ScrollPhase, ScrollPhaseChangeContext) -> Void

    init(base: Base, action: @escaping (ScrollPhase, ScrollPhase, ScrollPhaseChangeContext) -> Void) {
        self.base = base
        self.action = action
    }

    var body: some View {
        let box = box
        let action = action
        return base.revised { node in
            func attach(_ node: inout Node) {
                node.materialize()
                if node.type == ScrollViewContract.nodeType || node.type == .composed {
                    node.addHandler(.scrollGeometryChanged) {
                        guard let numbers = MemberValues.carried(
                            EventBuffer.current, by: "scrollGeometryChanged", as: [Double].self)
                        else { return }
                        if numbers.count == 20, let current = ScrollGeometry(numbers: Array(numbers[10..<20])) {
                            box.geometry = current
                        } else if let current = ScrollGeometry(numbers: numbers) {
                            box.geometry = current
                        }
                    }
                    for event in [ScrollViewContract.scrollXChanged.token, ScrollViewContract.scrollYChanged.token] {
                        node.addHandler(event) {
                            guard box.phase != .interacting else { return }
                            let previous = box.phase
                            box.phase = .interacting
                            action(previous, .interacting, ScrollPhaseChangeContext(geometry: box.geometry))
                        }
                    }
                    node.addHandler(ScrollViewContract.scrollStopped.token) {
                        guard box.phase != .idle else { return }
                        let previous = box.phase
                        box.phase = .idle
                        action(previous, .idle, ScrollPhaseChangeContext(geometry: box.geometry))
                    }
                    return
                }
                for index in node.children.indices { attach(&node.children[index]) }
            }
            attach(&node)
        }
    }
}

private final class ScrollPhaseBox: @unchecked Sendable {
    var phase: ScrollPhase = .idle
    var geometry = ScrollGeometry()
}

/// Observe the binding here, not in the body that constructed the scroller.
private struct PositionedScroll: View {
    let content: ModifiedContent
    let position: Binding<ScrollPosition>
    let anchor: UnitPoint?

    var body: some View {
        let request = position.wrappedValue.request(anchor: anchor)
        return content.revised { node in
            func positionScrollView(_ node: inout Node) {
                // A ViewModifier's `content` (and composed views wrapping a ScrollView)
                // is still a `.composed` placeholder here; `Stateful.expand` merges
                // properties and event handlers onto its expanded ScrollView root.
                if node.type == ScrollViewContract.nodeType || node.type == .composed {
                    if let request { node.write(ScrollViewContract.positionRequest, request) }
                    if request?.edge == .bottom { node.write(ScrollViewContract.defaultScrollAnchor, .bottom) }
                    if request?.edge == .top { node.write(ScrollViewContract.defaultScrollAnchor, .top) }
                    for event in [ScrollViewContract.scrollXChanged.token, ScrollViewContract.scrollYChanged.token] {
                        node.addHandler(event) {
                            if !position.wrappedValue.isPositionedByUser
                                || position.wrappedValue.edge != nil
                                || position.wrappedValue.viewID != nil
                                || position.wrappedValue.x != nil
                                || position.wrappedValue.y != nil {
                                position.wrappedValue.userScrolled()
                            }
                        }
                    }
                    return
                }
                node.materialize()
                for index in node.children.indices { positionScrollView(&node.children[index]) }
            }
            positionScrollView(&node)
        }
    }
}
