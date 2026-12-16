//
//  GTKBrush.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIGTK

/// A fill: nothing, one colour, or a gradient's stops over a geometry in fractions of what it paints.
/// Design: docs/design/types/brushes.md#as-a-host-is-handed-it
enum GTKBrush: Equatable {
    case none
    case solid(GdkRGBA)
    case linear(from: (Double, Double), to: (Double, Double), stops: [GTKColorStop])
    case radial(center: (Double, Double), radius: Double, stops: [GTKColorStop])
    case material(Int32)

    /// The brush the tree's `value` describes, read by the host layer's rule (`HostBrush`), in GDK's colours.
    init(_ value: HostValue?) {
        switch HostBrush(value) {
        case .none: self = .none
        case .solid(let color): self = GTKBrush.rgba(color).map { .solid($0) } ?? .none
        case .linear(let from, let to, let stops):
            self = .linear(from: (from.x, from.y), to: (to.x, to.y), stops: GTKBrush.stops(stops))
        case .radial(let center, let radius, let stops):
            self = .radial(center: (center.x, center.y), radius: radius, stops: GTKBrush.stops(stops))
        case .material(let kind): self = .material(kind)
        }
    }

    /// A gradient's stops in GDK's colours.
    private static func stops(_ stops: [HostBrush.Stop]) -> [GTKColorStop] {
        stops.compactMap { stop in rgba(stop.color).map { GTKColorStop(offset: stop.offset, color: $0) } }
    }

    /// The brush's colour, or its first stop's - what a line of one colour draws with it. A material answers its
    /// approximation: the room's colour, as translucent as the material is thin.
    var firstColor: GdkRGBA? {
        switch self {
        case .none: nil
        case .solid(let color): color
        case .linear(_, _, let stops), .radial(_, _, let stops): stops.first?.color
        case .material(let kind): GTKBrush.materialColor(kind)
        }
    }

    /// What a material paints as where no frosted backing is drawn: a grey the theme's surfaces stand for, as
    /// translucent as `Material.Kind` is thin.
    static func materialColor(_ kind: Int32) -> GdkRGBA {
        let alpha: Float = switch kind {
        case 1: 0.2   // ultraThin
        case 2: 0.35  // thin
        case 3: 0.5   // regular
        case 4: 0.65  // thick
        case 5: 0.8   // ultraThick
        default: 0.5  // bar, and anything else
        }
        return GdkRGBA(red: 0.5, green: 0.5, blue: 0.55, alpha: alpha)
    }

    /// A colour as GDK's.
    static func rgba(_ value: HostValue) -> GdkRGBA? {
        guard let channels = value.color else { return nil }
        return GdkRGBA(
            red: Float(channels.red) / 255, green: Float(channels.green) / 255,
            blue: Float(channels.blue) / 255, alpha: Float(channels.alpha) / 255)
    }

    /// Paints `bounds` with the brush: a radial gradient is a circle, its radius the one reach (`HostBrush.reach`)
    /// across and down.
    /// Design: docs/design/types/brushes.md#geometry-in-fractions
    func paint(_ snapshot: OpaquePointer, _ bounds: graphene_rect_t) {
        var bounds = bounds
        let (x, y) = (Double(bounds.origin.x), Double(bounds.origin.y))
        let (width, height) = (Double(bounds.size.width), Double(bounds.size.height))
        func point(_ fraction: (Double, Double)) -> graphene_point_t {
            graphene_point_t(x: Float(x + fraction.0 * width), y: Float(y + fraction.1 * height))
        }

        switch self {
        case .none:
            return
        case .solid(var color):
            gtk_snapshot_append_color(snapshot, &color, &bounds)
        case .linear(let from, let to, let stops):
            var start = point(from)
            var end = point(to)
            let native = stops.map(\.native)
            native.withUnsafeBufferPointer {
                gtk_snapshot_append_linear_gradient(snapshot, &bounds, &start, &end, $0.baseAddress, gsize($0.count))
            }
        case .radial(let center, let radius, let stops):
            var middle = point(center)
            // Gsk asserts hradius > 0; a nil-sized box degenerates to its last stop.
            let reach = max(Float(HostBrush.reach(of: radius, width: width, height: height)), .ulpOfOne)
            let native = stops.map(\.native)
            native.withUnsafeBufferPointer {
                gtk_snapshot_append_radial_gradient(
                    snapshot, &bounds, &middle, reach, reach, 0, 1, $0.baseAddress, gsize($0.count))
            }
        case .material(let kind):
            var color = GTKBrush.materialColor(kind)
            gtk_snapshot_append_color(snapshot, &color, &bounds)
        }
    }

    static func == (lhs: GTKBrush, rhs: GTKBrush) -> Bool {
        switch (lhs, rhs) {
        case (.none, .none): true
        case (.solid(let a), .solid(let b)): GTKColorStop.same(a, b)
        case (.linear(let a, let b, let c), .linear(let d, let e, let f)): a == d && b == e && c == f
        case (.radial(let a, let b, let c), .radial(let d, let e, let f)): a == d && b == e && c == f
        case (.material(let a), .material(let b)): a == b
        default: false
        }
    }
}

/// A gradient's stop: where it stands, from 0 to 1, and its colour.
struct GTKColorStop: Equatable {
    let offset: Double
    let color: GdkRGBA

    var native: GskColorStop { GskColorStop(offset: Float(offset), color: color) }

    static func == (lhs: GTKColorStop, rhs: GTKColorStop) -> Bool {
        lhs.offset == rhs.offset && same(lhs.color, rhs.color)
    }

    /// Whether two colours are the same, channel for channel.
    static func same(_ a: GdkRGBA, _ b: GdkRGBA) -> Bool {
        a.red == b.red && a.green == b.green && a.blue == b.blue && a.alpha == b.alpha
    }
}
