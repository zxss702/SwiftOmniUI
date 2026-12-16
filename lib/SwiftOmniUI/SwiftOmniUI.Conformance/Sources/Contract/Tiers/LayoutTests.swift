//
//  LayoutTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/11/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `LayoutContract` on a host: a layout cuts what it holds to its outline where it clips and not otherwise, lets a
/// press through where nothing it holds stands where it says so, and keeps clear of the edges it avoids - each case
/// made for every layout.
@_spi(Host) public enum LayoutTests: ConformanceFamily {
    public static let name = "Layout"

    public static var cases: [ConformanceCase] {
        Specimens.wearing(LayoutContract.self).flatMap { element in
            [
                clipped(element), throughIt(element), shaped(element),
                Aspects.holds(LayoutContract.ignoresSafeArea, on: element, .uniform(.container), then: .uniform(.none)),
                Aspects.holds(LayoutContract.clipsContent, on: element, false, then: true),
                Aspects.holds(LayoutContract.letsInputThrough, on: element, false, then: true),
                Aspects.holds(LayoutContract.hitShape, on: element, .rectangle, then: .circle),
                Aspects.holds(LayoutContract.scrollTargetLayout, on: element, true, then: false),
            ]
        }
    }

    /// What a layout holds drawn past its edge - moved there, which its arithmetic does not see - shows until the tree
    /// says it clips, and then shows no more.
    static func clipped(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).cutsWhatItHoldsToItsOutlineWhereItClips", proves: [
            Covered(LayoutContract.clipsContent, on: element),
        ], needs: [Covered(ButtonContract.clicked), Covered(RectangleContract.self)]) { s in
            // GridRow is a structural marker; it cannot be sampled as a
            // standalone layout. Do not substitute a VStack for a missing
            // native surface if a backend declares this case realized.
            guard element != "GridRow" else { throw DriverCannot("sample a GridRow clipping surface") }
            let clips = State(wrappedValue: false)
            s.start {
                VStack {
                    ZStack {
                        Holding.layout(element, clips: clips.wrappedValue, width: 40, height: 40, clippingFixture: true) {
                            Rectangle().fill(.red).frame(width: 20).frame(height: 20).horizontalAlignment(.start).verticalAlignment(.start)
                                .offset(x: 24, y: 0).id("clip-ink")
                        }
                    }
                    .frame(width: 100).frame(height: 100).id("room")
                    Button("Clip").onClicked { clips.wrappedValue = true }.id("change")
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let room = try s.element("room")
            let layout = try s.element("layout")
            let ink = try s.element("clip-ink")
            try s.settle { try s.place(of: ink).width > 0 }
            let capture = try s.place(of: room)
            let holder = try s.place(of: layout)
            let source = try s.place(of: ink)
            let edge = holder.x + holder.width
            let left = max(holder.x, source.x)
            let right = source.x + source.width
            let top = max(holder.y, source.y)
            let bottom = min(holder.y + holder.height, source.y + source.height)
            let straddlesEdge = edge - left > 2 && right - edge > 2 && bottom - top > 2
            s.expect(straddlesEdge, true, "the visible ink must physically straddle the layout's right edge")
            guard straddlesEdge else { return }
            let y = (top + bottom) / 2 - capture.y
            let inside = Point((left + edge) / 2 - capture.x, y)
            let outside = Point((edge + right) / 2 - capture.x, y)
            try s.settle { try s.shows(.red, on: room, at: outside) }
            s.expect(try s.color(of: room, at: outside), .red, "past its edge, shown")
            s.expect(try s.color(of: room, at: inside), .red, "inside, shown before clipping")

            try s.perform(.activate, on: s.element("change"))
            try s.settle { try s.color(of: room, at: outside) == nil }
            s.expect(try s.color(of: room, at: outside), nil, "cut once it clips")
            s.expect(try s.color(of: room, at: inside), .red, "inside, still shown")
        }
    }

    /// A press on a layout where it holds nothing reaches what stands beneath it once the tree lets input through.
    static func throughIt(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).letsAPressThroughWhereItHoldsNothing", proves: [
            Covered(LayoutContract.letsInputThrough, on: element),
        ], needs: [Covered(ButtonContract.clicked)]) { s in
            let through = State(wrappedValue: false)
            s.start {
                VStack {
                    ZStack {
                        ColorPicker(.blue).id("beneath")
                        Holding.layout(element, through: through.wrappedValue) {
                            ColorPicker(.red).frame(width: 20).frame(height: 20).horizontalAlignment(.start).verticalAlignment(.start)
                        }
                    }
                    .frame(width: 100).frame(height: 100)
                    Button("Through").onClicked { through.wrappedValue = true }.id("change")
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let beneath = try s.element("beneath")
            s.expect(try s.reaches(beneath, at: Point(60, 60)), false, "the layout over it takes the press")

            try s.perform(.activate, on: s.element("change"))
            try s.settle { try s.reaches(beneath, at: Point(60, 60)) }
            s.expect(try s.reaches(beneath, at: Point(60, 60)), true, "let through where it holds nothing")
        }
    }

    /// A press outside the layout's `hitShape` reaches what stands beneath it, while one inside the outline is the
    /// layout's - the circle naming the room a `.contentShape(Circle())` leaves open.
    static func shaped(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).confinesAPressToTheShapeItNames", proves: [
            Covered(LayoutContract.hitShape, on: element),
        ]) { s in
            s.start {
                VStack {
                    ZStack {
                        ColorPicker(.blue).id("beneath")
                        Holding.layout(element, hitShape: .circle) {
                            ColorPicker(.red).frame(width: 20).frame(height: 20).horizontalAlignment(.start).verticalAlignment(.start)
                        }
                    }
                    .frame(width: 100).frame(height: 100)
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let beneath = try s.element("beneath")
            s.expect(try s.reaches(beneath, at: Point(50, 50)), false, "inside the shape, the layout takes the press")
            s.expect(try s.reaches(beneath, at: Point(5, 95)), true, "outside it, the press reaches beneath")
        }
    }
}

/// A layout of each kind holding a view, as a layout's cases need it.
@MainActor enum Holding {
    /// A layout of `element`'s kind holding `content`, clipping and letting input through as said, as large as
    /// said where it is and then at its room's corner.
    static func layout(
        _ element: String, clips: Bool = false, through: Bool = false, width: Double? = nil, height: Double? = nil,
        hitShape: ContainerShape = .rectangle, clippingFixture: Bool = false,
        _ content: () -> any View
    ) -> any View {
        let held = content()
        var worn: [any Worn] = [Write(LayoutContract.clipsContent, clips), Write(LayoutContract.letsInputThrough, through)]
        if hitShape != .rectangle {
            worn += [Write(LayoutContract.hitShape, hitShape)]
        }
        if let width {
            worn += [Write(VisualElementContract.width, width), Write(ViewContract.horizontalAlignment, AxisAlignment.start)]
        }
        if let height {
            worn += [Write(VisualElementContract.height, height), Write(ViewContract.verticalAlignment, AxisAlignment.start)]
        }
        let dressing = Dressing(worn, id: "layout")
        switch element {
        case "CustomLayout": return dressing.dress(SpecimenLayout { held })
        case "Grid": return dressing.dress(Grid { held })
        case "HStack": return dressing.dress(HStack { held })
        case "ZStack": return dressing.dress(ZStack { held })
        case "LazyHStack" where clippingFixture: return dressing.dress(ModifiedContent(node: LazyHStack { held }.node))
        case "LazyVStack" where clippingFixture: return dressing.dress(ModifiedContent(node: LazyVStack { held }.node))
        case "LazyHGrid" where clippingFixture:
            return dressing.dress(ModifiedContent(node: LazyHGrid(rows: [GridItem(.fixed(40))]) { held }.node))
        case "LazyVGrid" where clippingFixture:
            return dressing.dress(ModifiedContent(node: LazyVGrid(columns: [GridItem(.fixed(40))]) { held }.node))
        case "Masked" where clippingFixture:
            return dressing.dress(ZStack { held }.mask {
                Rectangle().fill(.white).frame(width: 100, height: 100)
            })
        case "ScrollView" where clippingFixture: return dressing.dress(ScrollView { held })
        default: return dressing.dress(VStack { held })
        }
    }
}
