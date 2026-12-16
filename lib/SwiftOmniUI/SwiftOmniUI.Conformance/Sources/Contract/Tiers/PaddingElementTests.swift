//
//  PaddingElementTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/11/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `PaddingElementContract` on a host: what an element holds stands its padding in from its edges - a layout's
/// children, a control's words - and the padding the tree changes it to; each case made for every element wearing
/// the tier.
@_spi(Host) public enum PaddingElementTests: ConformanceFamily {
    public static let name = "PaddingElement"

    public static var cases: [ConformanceCase] {
        Specimens.wearing(PaddingElementContract.self).flatMap { element in
            if element == "CustomLayout" { return [customPadding()] }
            if element == "Masked" { return [maskedPadding()] }
            if LazyPaddingSpecimen.types.contains(element) { return [lazyPadding(element)] }
            return (holdsChildren(element) ? [keepsItsChildIn(element)] : [])
                + [Aspects.holds(PaddingElementContract.contentPadding, on: element, EdgeInsets(4), then: EdgeInsets(8, 2, 8, 2),
                                 with: Words.on(element))]
        }
    }

    /// Observe the near-edge geometry, not the padding value stored by
    /// the layout, while distant rows remain outside its native window.
    static func lazyPadding(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).contentPadding.holdsWhatTheTreeGivesAndChanges", proves: [
            Covered(PaddingElementContract.contentPadding, on: element),
        ], needs: [Covered(ButtonContract.clicked)]) { s in
            let vertical = element.hasPrefix("LazyV")
            let grid = element.hasSuffix("Grid")
            let type = NodeType(element)
            @MainActor func verify(count: Int) throws {
                let wide = State(wrappedValue: false)
                s.start {
                    VStack {
                        ScrollView(vertical ? .vertical : .horizontal) {
                            LazyPaddingSpecimen.layout(element, count: count, padding:
                                wide.wrappedValue ? EdgeInsets(8, 2, 8, 2) : EdgeInsets(4))
                        }
                        .horizontalAlignment(.fill).verticalAlignment(.fill)
                        .frame(width: 120, height: 100)
                        Button("Wider").onClicked { wide.wrappedValue = true }.id("change")
                    }
                    .horizontalAlignment(.start).verticalAlignment(.start)
                }
                s.settle { (try? s.element("lazy-padding-row-1")) != nil }
                let scroll = try s.element(ofType: .scrollView)
                let lazy = try s.element(ofType: type)
                let rows = try (0...1).map { try s.element("lazy-padding-row-\($0)") }
                @MainActor func local(_ id: MountedElement) throws -> [Double] {
                    let document = try s.place(of: lazy)
                    let cell = try s.place(of: id)
                    return [cell.x - document.x, cell.y - document.y, cell.width, cell.height].map { $0.rounded() }
                }
                @MainActor func check(_ left: Double, _ top: Double, _ cross: Double) throws {
                    let lane = grid ? cross / 2 : cross
                    let near = vertical ? [left, top, lane, 20] : [left, top, 20, lane]
                    let next = vertical
                        ? (grid ? [left + lane, top, lane, 20] : [left, top + 20, lane, 20])
                        : (grid ? [left, top + lane, 20, lane] : [left + 20, top, 20, lane])
                    try s.settle { try local(rows[0]) == near && local(rows[1]) == next }
                    let viewport = try s.place(of: scroll)
                    s.expect([viewport.width.rounded(), viewport.height.rounded()], [120, 100])
                    s.expect(try s.element(ofType: type) === lazy && lazy.enclosing(type: .scrollView) === scroll, true,
                             "the same lazy document and viewport stay mounted")
                    for (index, row) in rows.enumerated() {
                        s.expect(try s.element("lazy-padding-row-\(index)") === row && row.enclosing(type: type) === lazy, true)
                        s.expect(try local(row), index == 0 ? near : next, "the visible native row uses its padded room")
                    }
                    if count == 200 {
                        s.expect(lazy.children.count < 200 && (try? s.element("lazy-padding-row-199")) == nil,
                                 true, "distant rows stay unrealized")
                    } else {
                        let document = try s.place(of: lazy)
                        let last = try s.place(of: rows[1])
                        let trailing = vertical ? document.y + document.height - last.y - last.height
                                                : document.x + document.width - last.x - last.width
                        s.expect(trailing.rounded(), vertical ? top : left,
                                 "the naturally visible far edge has its own padding")
                    }
                }
                try check(4, 4, vertical ? 112 : 92)
                try s.perform(.activate, on: s.element("change"))
                try check(8, 2, vertical ? 104 : 96)
            }
            try verify(count: 200)
            try verify(count: 2)
        }
    }

    /// Check the proposal and room that reach the author's layout, then
    /// observe where its retained child actually stands in the native tree.
    static func customPadding() -> ConformanceCase {
        ConformanceCase("CustomLayout.contentPadding.holdsWhatTheTreeGivesAndChanges", proves: [
            Covered(PaddingElementContract.contentPadding, on: "CustomLayout"),
        ], needs: [Covered(ButtonContract.clicked)]) { s in
            let wide = State(wrappedValue: false)
            let measures = Received<ProposedViewSize>()
            let placements = Received<CustomPaddingProbe.Placement>()
            s.start {
                VStack {
                    CustomPaddingProbe(measures: measures, placements: placements) {
                        ColorPicker(.red).frame(width: 20, height: 20).id("custom-padding-child")
                    }
                    .setValue(PaddingElementContract.contentPadding,
                              wide.wrappedValue ? EdgeInsets(8, 2, 8, 2) : EdgeInsets(4))
                    .horizontalAlignment(.fill).verticalAlignment(.fill)
                    .frame(width: 100, height: 80)
                    Button("Wider").onClicked { wide.wrappedValue = true }.id("change")
                }
                .horizontalAlignment(.start).verticalAlignment(.start)
            }
            let custom = try s.element(ofType: CustomLayoutContract.nodeType)
            let child = try s.element("custom-padding-child")
            @MainActor func check(_ expected: Rect) throws {
                let proposal = ProposedViewSize(width: expected.width, height: expected.height)
                let placed = CustomPaddingProbe.Placement(bounds: expected, proposal: proposal)
                try s.settle {
                    let outer = try s.place(of: custom)
                    let native = try s.place(of: child)
                    return placements.values.contains(placed) && (native.x - outer.x).rounded() == expected.x
                        && (native.y - outer.y).rounded() == expected.y
                }
                s.expect(measures.values.contains(proposal), true, "the author measures the padded proposal")
                s.expect(placements.values.contains(placed), true, "the author arranges within the padded bounds")
                let outer = try s.place(of: custom)
                let native = try s.place(of: child)
                s.expect([outer.width.rounded(), outer.height.rounded()], [100, 80], "the outer layout stays fixed")
                s.expect([(native.x - outer.x).rounded(), (native.y - outer.y).rounded(),
                          native.width.rounded(), native.height.rounded()], [expected.x, expected.y, 20, 20])
                s.expect(try s.element(ofType: CustomLayoutContract.nodeType) === custom, true)
                s.expect(try s.element("custom-padding-child") === child, true)
            }
            try check(Rect(4, 4, 92, 72))
            try s.perform(.activate, on: s.element("change"))
            try check(Rect(8, 2, 84, 76))
        }
    }

    /// Both actual native layers take the same padded room; the alpha
    /// decoration must not move independently of the source.
    static func maskedPadding() -> ConformanceCase {
        ConformanceCase("Masked.contentPadding.holdsWhatTheTreeGivesAndChanges", proves: [
            Covered(PaddingElementContract.contentPadding, on: "Masked"),
        ], needs: [Covered(ButtonContract.clicked)]) { s in
            let wide = State(wrappedValue: false)
            s.start {
                VStack {
                    ColorPicker(.red)
                        .horizontalAlignment(.fill).verticalAlignment(.fill)
                        .mask { Rectangle().fill(.white).horizontalAlignment(.fill).verticalAlignment(.fill) }
                        .setValue(PaddingElementContract.contentPadding,
                                  wide.wrappedValue ? EdgeInsets(8, 2, 8, 2) : EdgeInsets(4))
                        .horizontalAlignment(.fill).verticalAlignment(.fill)
                        .frame(width: 100, height: 80)
                    Button("Wider").onClicked { wide.wrappedValue = true }.id("change")
                }
                .horizontalAlignment(.start).verticalAlignment(.start)
            }
            let masked = try s.element(ofType: MaskedContract.nodeType)
            let layers = masked.children
            guard layers.count == 2 else { return s.fail("expected a mounted source and a mounted alpha layer") }
            @MainActor func check(_ inset: [Double]) throws {
                @MainActor func geometry() throws -> [[Double]] {
                    let room = try s.place(of: masked)
                    return try layers.map { layer in
                        let box = try s.place(of: layer)
                        return [box.x - room.x, box.y - room.y,
                                room.x + room.width - box.x - box.width,
                                room.y + room.height - box.y - box.height].map { $0.rounded() }
                    }
                }
                try s.settle { try geometry() == [inset, inset] }
                let room = try s.place(of: masked)
                s.expect([room.width.rounded(), room.height.rounded()], [100, 80])
                s.expect(try geometry(), [inset, inset], "both native layers fill the identical padded room")
                s.expect(try s.element(ofType: MaskedContract.nodeType) === masked, true)
                s.expect(masked.children.count == 2 &&
                         zip(masked.children, layers).allSatisfy { $0.0 === $0.1 }, true, "the source and mask remain mounted")
            }
            try check([4, 4, 4, 4])
            try s.perform(.activate, on: s.element("change"))
            try check([8, 2, 8, 2])
        }
    }

    /// Whether `element` is a layout, whose padding its children's frames show.
    static func holdsChildren(_ element: String) -> Bool {
        ["Grid", "HStack", "VStack", "ZStack", "ScrollView"].contains(element)
    }

    /// A layout's child stands its padding in from the layout's corner, and the padding the tree changes it to.
    static func keepsItsChildIn(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).keepsItsChildItsPaddingIn", proves: [
            Covered(PaddingElementContract.contentPadding, on: element),
        ], needs: [Covered(ButtonContract.clicked)]) { s in
            let wide = State(wrappedValue: false)
            let frames = Received<[Double]>()
            s.start {
                VStack {
                    Padded.layout(element, padding: wide.wrappedValue ? EdgeInsets(20, 12, 0, 0) : EdgeInsets(10, 6, 0, 0)) {
                        ColorPicker(.red).frame(width: 20).frame(height: 20).horizontalAlignment(.start).verticalAlignment(.start)
                            .id("padding-child")
                            .onEvent(ViewContract.frameChanged) { frames.values.append($0) }
                    }
                    Button("Wider").onClicked { wide.wrappedValue = true }.id("change")
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }

            if element == "ScrollView" {
                let scroll = try s.element(ofType: .scrollView)
                let child = try s.element("padding-child")
                @MainActor func check(_ origin: [Double]) throws {
                    // The scroll document may extend under window chrome. Read
                    // the actual scroll and child in one window coordinate space.
                    try s.settle {
                        let outer = try s.place(of: scroll)
                        let inner = try s.place(of: child)
                        return [(inner.x - outer.x).rounded(), (inner.y - outer.y).rounded()] == origin
                    }
                    let frame = try s.place(of: child)
                    let scrollFrame = try s.place(of: scroll)
                    s.expect(scrollFrame.height.rounded(), 100, "the declared scroll frame stays in place")
                    s.expect([frame.width.rounded(), frame.height.rounded()], [20, 20])
                    s.expect([(frame.x - scrollFrame.x).rounded(), (frame.y - scrollFrame.y).rounded()],
                             origin, "the authored inset from the actual scroll view")
                    s.expect(frames.values.last.map(FrameReport.inWindow),
                             [frame.x.rounded(), frame.y.rounded()], "the frame event agrees with the native child")
                    s.expect(try s.element(ofType: .scrollView) === scroll, true)
                    s.expect(try s.element("padding-child") === child, true)
                }
                try check([10, 6])
                try s.perform(.activate, on: s.element("change"))
                try check([20, 12])
            } else {
                s.settle { frames.values.last.map(FrameReport.place)?.prefix(2) == [10, 6] }
                s.expect(frames.values.last.map(FrameReport.place).map { Array($0.prefix(2)) }, [10, 6])
                try s.perform(.activate, on: s.element("change"))
                s.settle { frames.values.last.map(FrameReport.place)?.prefix(2) == [20, 12] }
                s.expect(frames.values.last.map(FrameReport.place).map { Array($0.prefix(2)) }, [20, 12])
            }
        }
    }
}

/// A layout of each kind holding a view within its padding.
@MainActor enum Padded {
    /// A layout of `element`'s kind holding `content`, `padding` in.
    static func layout(_ element: String, padding: EdgeInsets, _ content: () -> any View) -> any View {
        let held = content()
        let dressing = Dressing([Write(PaddingElementContract.contentPadding, padding)], id: "layout")
        switch element {
        case "CustomLayout": return dressing.dress(SpecimenLayout { held })
        case "Grid": return dressing.dress(Grid { held })
        case "HStack": return dressing.dress(HStack { held })
        case "ZStack": return dressing.dress(ZStack { held })
        case "ScrollView": return dressing.dress(ScrollView { held }.frame(height: 100))
        default: return dressing.dress(VStack { held })
        }
    }
}

/// Records independently supplied measure and placement inputs. It never
/// reads the fixture's written padding.
private struct CustomPaddingProbe: Layout {
    struct Placement: Equatable, Sendable {
        let bounds: Rect
        let proposal: ProposedViewSize
    }

    let measures: Received<ProposedViewSize>
    let placements: Received<Placement>

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> Size {
        measures.values.append(proposal)
        return proposal.replacingUnspecifiedDimensions(by: Size(width: 20, height: 20))
    }

    func placeSubviews(in bounds: Rect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        placements.values.append(Placement(bounds: bounds, proposal: proposal))
        subviews.first?.place(at: Point(x: bounds.x, y: bounds.y),
                              proposal: ProposedViewSize(width: 20, height: 20))
    }
}

@MainActor private enum LazyPaddingSpecimen {
    static let types = ["LazyHStack", "LazyVStack", "LazyHGrid", "LazyVGrid"]

    static func layout(_ type: String, count: Int, padding: EdgeInsets) -> any View {
        switch type {
        case "LazyVStack": return padded(LazyVStack(spacing: 0) { rows(vertical: true, count: count) }, padding)
        case "LazyHStack": return padded(LazyHStack(spacing: 0) { rows(vertical: false, count: count) }, padding)
        case "LazyVGrid":
            return padded(LazyVGrid(columns: [GridItem(.flexible(), spacing: 0), GridItem(.flexible(), spacing: 0)], spacing: 0) {
                rows(vertical: true, count: count)
            }, padding)
        default:
            return padded(LazyHGrid(rows: [GridItem(.flexible(), spacing: 0), GridItem(.flexible(), spacing: 0)], spacing: 0) {
                rows(vertical: false, count: count)
            }, padding)
        }
    }

    static func padded(_ view: any View, _ padding: EdgeInsets) -> ModifiedContent {
        ModifiedContent(node: view.node).setValue(PaddingElementContract.contentPadding, padding)
    }

    static func rows(vertical: Bool, count: Int) -> some View {
        ForEach(0..<count, id: \.self) { index in
            ColorPicker(.red).horizontalAlignment(.fill).verticalAlignment(.fill)
                .frame(width: vertical ? nil : 20, height: vertical ? 20 : nil)
                .id("lazy-padding-row-\(index)")
        }
    }
}
