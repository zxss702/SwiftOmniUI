//
//  WinUIPathView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// One of the six shapes: a Composition path in a zero-intrinsic-size XAML node,
/// its geometry drawn for the room it is given, filled and outlined.
/// Design: docs/design/platforms/winui/drawing.md#the-shapes
@MainActor
final class WinUIPathView: WinUIView {
    /// What the shape draws: a rectangle, its corners clockwise from the top left, or an ellipse, each filling its
    /// room and moved by its transform; or a geometry of its own, as flat commands, placed by its aspect and moved
    /// by its transform (`ShapeArithmetic.placement`).
    enum Geometry: Equatable {
        case rectangle([Double], transform: [Double]?)
        case ellipse(transform: [Double]?)
        case authored([Double], evenOdd: Bool, aspect: ContentMode?, transform: [Double]?)
    }

    private var geometry = Geometry.rectangle([0, 0, 0, 0], transform: nil)

    private var strokeWidth = 1.0

    /// The outline drawn, which the figure is inset by half of; none without a colour.
    private var outlineWidth = 0.0

    /// The device-independent geometry's bounds before placement.
    private var bounds = Rect(x: 0, y: 0, width: 0, height: 0)

    /// The geometry and the room it was last drawn for.
    private var drawn: (geometry: Geometry, width: Double, height: Double, inset: Double)?

    /// How the figure is painted, and the size of the figure WinUI maps its brushes over.
    private var painting: (fill: WinUIBrush, stroke: WinUIBrush, dashes: [Double], dashOffset: Double,
                           cap: LineCap, join: LineJoin, miter: Double)?
    private var figure = LayoutSize(width: 0, height: 0)
    private(set) var drawsInk = false

    init(gpuOnly: Bool = false) {
        if gpuOnly {
            super.init(gpuLeafReportsAllocationFromArrange: true) { number in swiftomniui_winui_path_make(number) }
        } else {
            super.init(reportsAllocationFromArrange: true) { number in swiftomniui_winui_path_make(number) }
        }
    }

    override var canRecycle: Bool {
        !hasNativeHandle && isLayoutOnly && canRecycleBase
    }

    /// Whether this shape's geometry can be rendered directly on the host GPU DisplayLayer.
    var canDrawInDisplayList: Bool {
        switch geometry {
        case .rectangle(_, let transform): transform == nil
        case .ellipse(let transform): transform == nil
        case .authored(_, _, let aspect, let transform): aspect == nil && transform == nil
        }
    }

    override var drawsIntoHostDisplayList: Bool {
        isLayoutOnly && drawsInk && canDrawInDisplayList
    }

    override func layoutOnlyChanged() {
        if !isLayoutOnly {
            if opacity < 1 { swiftomniui_winui_set_opacity(presentationHandle, effectiveOpacity) }
            if !isShown { swiftomniui_winui_set_shown(presentationHandle, false) }
            if drawsInk {
                drawn = nil
                sendPainting()
                if let committedFrame { draw(in: committedFrame) }
            }
        }
    }

    override func emitDisplayItems(into list: inout DisplayList, origin: Point, size: LayoutSize) {
        guard drawsInk, let painting, size.width > 0, size.height > 0 else { return }
        let alpha = effectiveOpacity
        guard alpha > 0 else { return }
        let rect = Rect(x: origin.x, y: origin.y, width: size.width, height: size.height)
        let strokeW = painting.stroke.drawsInk ? strokeWidth : 0
        let fillBrush = painting.fill.displayBrush(over: size)
        let strokeBrush = painting.stroke.displayBrush(over: size)
        switch geometry {
        case .rectangle(let radii, nil):
            let tl = radii.count > 0 ? radii[0] : 0
            let tr = radii.count > 1 ? radii[1] : tl
            let br = radii.count > 2 ? radii[2] : tl
            let bl = radii.count > 3 ? radii[3] : tl
            list.append(.roundedRect(
                rect: rect, topLeft: tl, topRight: tr, bottomRight: br, bottomLeft: bl,
                fill: fillBrush, stroke: strokeBrush, strokeWidth: strokeW, opacity: alpha))
        case .ellipse(nil):
            list.append(.ellipse(
                rect: rect, fill: fillBrush, stroke: strokeBrush, strokeWidth: strokeW, opacity: alpha))
        case .authored(var commands, let evenOdd, nil, nil):
            if let sourceElement,
               let live = CoreLink().shapePath(for: sourceElement.id, size: Size(size.width, size.height)) {
                commands = live
            }
            guard !commands.isEmpty else { return }
            list.append(.path(
                rect: rect, commands: commands, evenOdd: evenOdd,
                fill: fillBrush, stroke: strokeBrush, strokeWidth: strokeW,
                dashes: painting.dashes, dashOffset: painting.dashOffset,
                cap: painting.cap.rawValue, join: painting.join.rawValue,
                miter: painting.miter, opacity: alpha))
        default:
            break
        }
    }

    override func prepareForRecycle() {
        super.prepareForRecycle()
        if drawsInk && hasNativeHandle {
            paint(fill: .none, stroke: .none, width: 1, outline: 0, dashes: [], dashOffset: 0,
                  cap: .flat, join: .miter, miter: 10)
        } else {
            strokeWidth = 1.0
            outlineWidth = 0.0
            painting = nil
            drawsInk = false
        }
        geometry = .rectangle([0, 0, 0, 0], transform: nil)
        bounds = Rect(x: 0, y: 0, width: 0, height: 0)
        drawn = nil
        figure = LayoutSize(width: 0, height: 0)
        if !hasNativeHandle { setLayoutOnly(true) } else { resetLayoutOnlyForPool() }
    }

    /// Paints the shape: its outline `width` wide - WinUI holding the width whatever it draws - and its figure
    /// inset by half of `outline`, the outline drawn: none without a colour.
    func paint(
        fill: WinUIBrush, stroke: WinUIBrush, width: Double, outline: Double, dashes: [Double], dashOffset: Double,
        cap: LineCap, join: LineJoin, miter: Double
    ) {
        let wasDrawing = drawsInk
        strokeWidth = ShapeArithmetic.strokeWidth(width)
        outlineWidth = ShapeArithmetic.strokeWidth(outline)
        painting = (fill, stroke, dashes, dashOffset, cap, join, miter)
        drawsInk = fill.drawsInk || (strokeWidth > 0 && stroke.drawsInk)
        if drawsInk != wasDrawing { drawn = nil }
        if isLayoutOnly {
            invalidateHostDisplayList()
            return
        }
        if drawsInk || wasDrawing { sendPainting() }
        if let committedFrame { draw(in: committedFrame) }
    }

    /// Hands WinUI the painting, its brushes over the figure's box: WinUI maps a shape's brush over its geometry.
    /// Design: docs/design/platforms/winui/drawing.md#a-box-and-its-brush
    private func sendPainting() {
        guard let painting else { return }
        painting.fill.withRelayBrush(over: figure) { fill in
            painting.stroke.withRelayBrush(over: figure) { stroke in
                swiftomniui_winui_path_paint(
                    handle, fill, stroke, strokeWidth, painting.dashes, Int32(painting.dashes.count),
                    painting.dashOffset, painting.cap.rawValue, painting.join.rawValue, painting.miter)
            }
        }
    }

    /// The figure's box is `size` now: brushes that follow it are painted again.
    private func standFigure(_ size: LayoutSize) {
        guard size != figure else { return }
        figure = size
        if let painting, painting.fill.followsSize || painting.stroke.followsSize { sendPainting() }
    }

    /// Draws `geometry`, now and whenever the room changes.
    func draw(_ geometry: Geometry) {
        self.geometry = geometry
        if isLayoutOnly {
            invalidateHostDisplayList()
            return
        }
        if let committedFrame { draw(in: committedFrame) }
    }

    /// A shape's geometry and paint never change its intrinsic size (which is always zero);
    /// only arranged/placement properties (`frame`, `aspectRatio`, etc.) affect layout.
    override var registeredPropertiesAffectSize: Bool { false }

    /// A shape has no size of its own: it takes the room its layout gives it, and asks WinUI for none.
    override func measure(width: Double?, height: Double?) -> LayoutSize {
        // Intrinsic arithmetic already knows the answer. Probing XAML here
        // replaces its prepared allocation with zero and makes every enclosing
        // layout restore that proposal. Native preparation still runs normally.
        return LayoutSize(width: 0, height: 0)
    }

    override func prepareMeasure(width: Double, height: Double? = nil) {}

    override func commitGeometry(in place: Rect) {
        guard !isLayoutOnly else { return }
        draw(in: place)
    }

    /// Runs `draw` with a transform's six numbers as WinUI's matrix takes them; with none where there is none, or
    /// where it is not six finite numbers.
    private static func moving(by transform: [Double]?, _ draw: (UnsafePointer<Double>?) -> Void) {
        guard let transform, transform.count == 6, transform.allSatisfy(\.isFinite) else { return draw(nil) }
        transform.withUnsafeBufferPointer { draw($0.baseAddress) }
    }

    /// Hands WinUI the geometry for `room`, again only where the room or the geometry changed.
    private func draw(in room: Rect) {
        guard drawsInk else { return }
        if case .authored(_, let evenOdd, let aspect, let transform) = geometry,
           let sourceElement,
           let commands = CoreLink().shapePath(for: sourceElement.id, size: Size(room.width, room.height)) {
            geometry = .authored(commands, evenOdd: evenOdd, aspect: aspect, transform: transform)
        }
        let inset: Double
        if case .authored = geometry { inset = 0 }
        else { inset = outlineWidth / 2 }
        if let drawn, drawn.geometry == geometry, drawn.width == room.width, drawn.height == room.height,
           drawn.inset == inset { return }

        if drawn?.geometry != geometry, case .authored(let commands, _, _, _) = geometry {
            var read = [0.0, 0.0, 0.0, 0.0]
            swiftomniui_winui_path_bounds(commands, Int32(commands.count), &read)
            bounds = Rect(x: read[0], y: read[1], width: read[2], height: read[3])
        }
        drawn = (geometry, room.width, room.height, inset)
        let filled = LayoutSize(width: max(room.width - 2 * inset, 0), height: max(room.height - 2 * inset, 0))
        switch geometry {
        case .rectangle(let radii, let transform):
            Self.moving(by: transform) { moved in
                swiftomniui_winui_path_draw(handle, 0, radii, nil, 0, false, moved, room.width, room.height, inset)
            }
            standFigure(filled)
        case .ellipse(let transform):
            Self.moving(by: transform) { moved in
                swiftomniui_winui_path_draw(handle, 1, nil, nil, 0, false, moved, room.width, room.height, inset)
            }
            standFigure(filled)
        case .authored(let commands, let evenOdd, let aspect, let transform):
            let placement = aspect.map { aspect in ShapeArithmetic.placement(
                of: bounds, in: LayoutSize(width: room.width, height: room.height), aspect: aspect,
                transform: transform) } ?? transform ?? [1, 0, 0, 1, 0, 0]
            swiftomniui_winui_path_draw(
                handle, 2, nil, commands, Int32(commands.count), evenOdd, placement, room.width, room.height, inset)
            standFigure(LayoutSize(
                width: bounds.width * (placement[0] * placement[0] + placement[1] * placement[1]).squareRoot(),
                height: bounds.height * (placement[2] * placement[2] + placement[3] * placement[3]).squareRoot()))
        }
    }
}
