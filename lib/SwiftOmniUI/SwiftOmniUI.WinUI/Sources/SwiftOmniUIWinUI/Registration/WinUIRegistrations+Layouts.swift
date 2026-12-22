//
//  WinUIRegistrations+Layouts.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

extension WinUIRegistrations {
    /// The stacks, the grid and the ZStack: the room a layout leaves around and between its children, and the box
    /// it paints.
    static func layouts(_ registry: Registry<WinUIView>) {
        registry.add(VStackContract.self, create: { _ in WinUIRecyclePool.dequeueStack(axis: .vertical) }) { stack in
            stack.applies(stackMembers) { view, values in applyStack(view, values) }
            stack.applies(boxMembers) { view, values in applyBox(view, values) }
            stack.property(VisualElementContract.ignoresInput) { view, ignores in view.setIgnoresInput(ignores ?? false) }
        }

        registry.add(HStackContract.self, create: { _ in WinUIRecyclePool.dequeueStack(axis: .horizontal) }) { stack in
            stack.applies(stackMembers) { view, values in applyStack(view, values) }
            stack.applies(boxMembers) { view, values in applyBox(view, values) }
            stack.property(VisualElementContract.ignoresInput) { view, ignores in view.setIgnoresInput(ignores ?? false) }
        }

        registry.add(GridContract.self, create: { _ in WinUIRecyclePool.dequeueGrid() }) { grid in
            grid.applies([
                GridContract.rows, GridContract.columns, GridContract.contentSizedTracks,
                GridContract.rowSpacing, GridContract.columnSpacing,
                GridContract.flowColumns,
                PaddingElementContract.contentPadding,
            ]) { view, values in
                view.contentSizedTracks = values[GridContract.contentSizedTracks] ?? false
                view.rows = values[GridContract.rows] ?? []
                view.columns = values[GridContract.columns] ?? []
                view.flowColumns = values[GridContract.flowColumns] ?? []
                view.rowSpacing = values[GridContract.rowSpacing] ?? 0
                view.columnSpacing = values[GridContract.columnSpacing] ?? 0
                view.padding = values[PaddingElementContract.contentPadding] ?? EdgeInsets(0)
            }
            grid.applies(boxMembers) { view, values in applyBox(view, values) }
            grid.applies([GridContract.scrollHeader, GridContract.scrollRuler, GridContract.scrollBootstrap]) { view, values in
                if let header = values[GridContract.scrollHeader] {
                    header.withCString { swiftomniui_winui_scroll_chrome(view.handle, $0, 1) }
                } else if let ruler = values[GridContract.scrollRuler] {
                    ruler.withCString { swiftomniui_winui_scroll_chrome(view.handle, $0, 2) }
                } else if let bootstrap = values[GridContract.scrollBootstrap] {
                    bootstrap.withCString { swiftomniui_winui_scroll_chrome(view.handle, $0, 3) }
                } else {
                    swiftomniui_winui_scroll_chrome(view.handle, nil, 0)
                }
            }
            grid.property(VisualElementContract.ignoresInput) { view, ignores in view.setIgnoresInput(ignores ?? false) }
        }

        registry.add(CustomLayoutContract.self, create: { _ in WinUICustomLayoutView() }) { layout in
            layout.property(PaddingElementContract.contentPadding) { view, padding in view.padding = padding ?? EdgeInsets(0) }
            layout.applies(boxMembers) { view, values in applyBox(view, values) }
            layout.property(VisualElementContract.ignoresInput) { view, ignores in view.setIgnoresInput(ignores ?? false) }
        }

        registry.add(LazyVStackContract.self, madeByHost: WinUILazyStackView.self) { lazy in
            lazy.applies(stackMembers + [LazyVStackContract.items, LazyVStackContract.estimatedItemHeight]) { view, values in
                view.spacing = values[StackBaseContract.spacing]
                view.padding = values[PaddingElementContract.contentPadding] ?? EdgeInsets(0)
                view.estimatedItemHeight = values[LazyVStackContract.estimatedItemHeight]
            }
            lazy.applies(boxMembers) { view, values in applyBox(view, values) }
            lazy.property(VisualElementContract.ignoresInput) { view, ignores in view.setIgnoresInput(ignores ?? false) }
            lazy.raises(LazyVStackContract.realizedChanged)
            lazy.raises(LazyVStackContract.leadingItemChanged)
            lazy.raises(LazyVStackContract.visibleItemsChanged)
        }

        registry.add(LazyHStackContract.self, madeByHost: WinUILazyStackView.self) { lazy in
            lazy.applies(stackMembers + [LazyHStackContract.items]) { view, values in
                view.spacing = values[StackBaseContract.spacing]
                view.padding = values[PaddingElementContract.contentPadding] ?? EdgeInsets(0)
            }
            lazy.applies(boxMembers) { view, values in applyBox(view, values) }
            lazy.property(VisualElementContract.ignoresInput) { view, ignores in view.setIgnoresInput(ignores ?? false) }
            lazy.raises(LazyHStackContract.realizedChanged)
        }

        registry.add(LazyVGridContract.self, madeByHost: WinUILazyGridView.self) { grid in
            grid.property(ViewContract.horizontalContentAlignment) { view, alignment in
                view.trackAlignment = alignment ?? .center
            }
            grid.applies([
                LazyVGridContract.items, LazyVGridContract.flowColumns, LazyVGridContract.rowSpacing,
                LazyVGridContract.columnSpacing, PaddingElementContract.contentPadding,
            ]) { view, values in
                view.tracks = values[LazyVGridContract.flowColumns] ?? []
                view.runSpacing = values[LazyVGridContract.rowSpacing] ?? 0
                view.trackSpacing = values[LazyVGridContract.columnSpacing] ?? 0
                view.padding = values[PaddingElementContract.contentPadding] ?? EdgeInsets(0)
            }
            grid.applies(boxMembers) { view, values in applyBox(view, values) }
            grid.applies([GridContract.scrollHeader, GridContract.scrollRuler, GridContract.scrollBootstrap]) { view, values in
                if let header = values[GridContract.scrollHeader] {
                    header.withCString { swiftomniui_winui_scroll_chrome(view.handle, $0, 1) }
                } else if let ruler = values[GridContract.scrollRuler] {
                    ruler.withCString { swiftomniui_winui_scroll_chrome(view.handle, $0, 2) }
                } else if let bootstrap = values[GridContract.scrollBootstrap] {
                    bootstrap.withCString { swiftomniui_winui_scroll_chrome(view.handle, $0, 3) }
                } else {
                    swiftomniui_winui_scroll_chrome(view.handle, nil, 0)
                }
            }
            grid.property(VisualElementContract.ignoresInput) { view, ignores in view.setIgnoresInput(ignores ?? false) }
            grid.raises(LazyVGridContract.realizedChanged)
        }

        registry.add(LazyHGridContract.self, madeByHost: WinUILazyGridView.self) { grid in
            grid.property(ViewContract.verticalContentAlignment) { view, alignment in
                view.trackAlignment = alignment ?? .center
            }
            grid.applies([
                LazyHGridContract.items, LazyHGridContract.flowRows, LazyHGridContract.rowSpacing,
                LazyHGridContract.columnSpacing, PaddingElementContract.contentPadding,
            ]) { view, values in
                view.tracks = values[LazyHGridContract.flowRows] ?? []
                view.runSpacing = values[LazyHGridContract.columnSpacing] ?? 0
                view.trackSpacing = values[LazyHGridContract.rowSpacing] ?? 0
                view.padding = values[PaddingElementContract.contentPadding] ?? EdgeInsets(0)
            }
            grid.applies(boxMembers) { view, values in applyBox(view, values) }
            grid.applies([GridContract.scrollHeader, GridContract.scrollRuler, GridContract.scrollBootstrap]) { view, values in
                if let header = values[GridContract.scrollHeader] {
                    header.withCString { swiftomniui_winui_scroll_chrome(view.handle, $0, 1) }
                } else if let ruler = values[GridContract.scrollRuler] {
                    ruler.withCString { swiftomniui_winui_scroll_chrome(view.handle, $0, 2) }
                } else if let bootstrap = values[GridContract.scrollBootstrap] {
                    bootstrap.withCString { swiftomniui_winui_scroll_chrome(view.handle, $0, 3) }
                } else {
                    swiftomniui_winui_scroll_chrome(view.handle, nil, 0)
                }
            }
            grid.property(VisualElementContract.ignoresInput) { view, ignores in view.setIgnoresInput(ignores ?? false) }
            grid.raises(LazyHGridContract.realizedChanged)
        }

        registry.add(ZStackContract.self, create: { _ in WinUIZStackView() }) { layout in
            layout.property(PaddingElementContract.contentPadding) { view, padding in view.padding = padding ?? EdgeInsets(0) }
            layout.applies(boxMembers) { view, values in applyBox(view, values) }
            layout.property(VisualElementContract.ignoresInput) { view, ignores in view.setIgnoresInput(ignores ?? false) }
        }

        // Windows composites the complete mask subtree's alpha with the source;
        // both keep their native controls and the content's allocated room.
        // Design: docs/design/platforms/winui/drawing.md#a-mask
        registry.add(MaskedContract.self, create: { _ in WinUIMaskedView() }) { layout in
            layout.property(PaddingElementContract.contentPadding) { view, padding in view.padding = padding ?? EdgeInsets(0) }
            layout.applies(boxMembers) { view, values in applyBox(view, values) }
            layout.property(VisualElementContract.ignoresInput) { view, ignores in view.setIgnoresInput(ignores ?? false) }
        }

        // Where the user moves it is reported by the element, on the display.s frames.
        // Design: docs/design/platforms/winui/layout.md#scrolling
        registry.add(ScrollViewContract.self, create: { _ in WinUIScrollView() }) { scroll in
            scroll.applies([
                ScrollViewContract.orientation, ScrollViewContract.verticalScrollIndicators,
                ScrollViewContract.horizontalScrollIndicators, ScrollViewContract.scrollOffset,
                ScrollViewContract.defaultScrollAnchor, ScrollViewContract.scrollBounceBehavior,
                ScrollViewContract.scrollBounceAxes, ScrollViewContract.isScrollDisabled,
                ScrollViewContract.positionRequest,
                PaddingElementContract.contentPadding,
            ]) { view, values in
                view.apply(
                    orientation: values[ScrollViewContract.orientation] ?? .vertical,
                    padding: values[PaddingElementContract.contentPadding] ?? EdgeInsets(0),
                    verticalBar: values[ScrollViewContract.verticalScrollIndicators] ?? .automatic,
                    horizontalBar: values[ScrollViewContract.horizontalScrollIndicators] ?? .automatic,
                    defaultAnchor: values[ScrollViewContract.defaultScrollAnchor],
                    offset: values.changed(ScrollViewContract.scrollOffset) ? values[ScrollViewContract.scrollOffset] : nil,
                    bounce: values[ScrollViewContract.scrollBounceBehavior] ?? .automatic,
                    bounceAxes: values[ScrollViewContract.scrollBounceAxes] ?? [.vertical, .horizontal],
                    position: values[ScrollViewContract.positionRequest],
                    inputDisabled: values[ScrollViewContract.isScrollDisabled] ?? false)
            }
            scroll.applies([
                VisualElementContract.background,
                BorderElementContract.shape, BorderElementContract.stroke, BorderElementContract.strokeWidth,
                LayoutContract.clipPath, LayoutContract.clipFillRule,
            ]) { view, values in
                // A scroller always cuts what it shows to its bounds; a shape cuts it to the shape.
                view.setPathClip(values[LayoutContract.clipPath], evenOdd: (values[LayoutContract.clipFillRule] ?? .nonzero) == .evenOdd)
                view.setBackground(values[VisualElementContract.background]?.propValue)
                view.setOutline(
                    stroke: values[BorderElementContract.stroke]?.propValue,
                    width: values[BorderElementContract.strokeWidth],
                    shape: values[BorderElementContract.shape]?.propValue,
                    clips: values[BorderElementContract.shape] != nil)
            }
            scroll.property(LayoutContract.clipsContent) { view, clips in
                view.clipsViewport = clips ?? true
            }
            scroll.property(ScrollViewContract.repeatedSnapStride) { view, stride in
                view.scroller.setSnapStride(stride ?? Point(x: 0, y: 0))
            }

            scroll.property(ScrollViewContract.toolbarBackgroundPartitionDisabled) { view, disabled in
                swiftomniui_winui_toolbar_partition_disabled(view.scroller.handle, disabled ?? false)
            }
            scroll.property(ScrollViewContract.scrollChrome) { view, id in
                if let id {
                    id.withCString { swiftomniui_winui_scroll_chrome(view.scroller.handle, $0, 0) }
                } else {
                    swiftomniui_winui_scroll_chrome(view.scroller.handle, nil, 0)
                }
            }
            scroll.raises(ScrollViewContract.scrollGeometryChanged)
            scroll.raises(ScrollViewContract.scrollXChanged)
            scroll.raises(ScrollViewContract.scrollYChanged)
            scroll.raises(ScrollViewContract.scrollStopped)
        }
    }

    /// What every layout takes of its own box: what fills it, its outline, its shape and its cut.
    private static let boxMembers: [any ContractMember] = [
        VisualElementContract.background,
        BorderElementContract.stroke, BorderElementContract.strokeWidth, BorderElementContract.shape,
        LayoutContract.clipsContent, LayoutContract.clipPath, LayoutContract.clipFillRule,
    ]

    private static func applyBox<Realized: ElementContract>(_ view: WinUILayoutView, _ values: ElementValues<Realized>) {
        if values.changed(LayoutContract.clipPath) || values.changed(LayoutContract.clipFillRule) {
            view.setPathClip(values[LayoutContract.clipPath], evenOdd: (values[LayoutContract.clipFillRule] ?? .nonzero) == .evenOdd)
        }
        let fillChanged = values.changed(VisualElementContract.background)
        let outlineChanged = values.changed(BorderElementContract.stroke)
            || values.changed(BorderElementContract.strokeWidth)
            || values.changed(BorderElementContract.shape)
            || values.changed(LayoutContract.clipsContent)
        if fillChanged || outlineChanged {
            view.setBox(
                fill: fillChanged ? values[VisualElementContract.background]?.propValue : nil,
                fillChanged: fillChanged,
                stroke: outlineChanged ? values[BorderElementContract.stroke]?.propValue : nil,
                width: outlineChanged ? values[BorderElementContract.strokeWidth] : nil,
                shape: outlineChanged ? values[BorderElementContract.shape]?.propValue : nil,
                clips: outlineChanged ? (values[LayoutContract.clipsContent] ?? false) : false,
                outlineChanged: outlineChanged)
        }
    }

    /// What both stacks take: the space between their children, and the space inside their own edge.
    private static let stackMembers: [any ContractMember] = [
        StackBaseContract.spacing, PaddingElementContract.contentPadding,
    ]

    private static func applyStack<Realized: ElementContract>(_ view: WinUIStackView, _ values: ElementValues<Realized>) {
        view.spacing = values[StackBaseContract.spacing]
        view.padding = values[PaddingElementContract.contentPadding] ?? EdgeInsets(0)
    }
}
