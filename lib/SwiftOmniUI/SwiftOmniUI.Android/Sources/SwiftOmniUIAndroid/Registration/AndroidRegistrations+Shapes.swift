//
//  AndroidRegistrations+Shapes.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/24.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension AndroidRegistrations {
    /// The six shapes: a rectangle and an ellipse filling their room, and a line, a path, a polygon and a
    /// polyline drawn from their own geometry - each filled, outlined and placed as the shape tier says.
    static func shapes(_ registry: Registry<AndroidView>) {
        registry.add(RectangleContract.self, create: { _ in AndroidShapeView() }) { shape in
            shape.applies(shapeMembers + [RectangleContract.cornerRadius]) { view, values in
                draw(view, values, .rectangle(values[RectangleContract.cornerRadius]))
            }
        }
        registry.add(EllipseContract.self, create: { _ in AndroidShapeView() }) { shape in
            shape.applies(shapeMembers) { view, values in draw(view, values, .ellipse) }
        }
        registry.add(PathContract.self, create: { _ in AndroidShapeView() }) { shape in
            shape.applies(shapeMembers + [PathContract.data, PathContract.commands]) { view, values in
                let geometry: HostPath?
                if let data = values[PathContract.data] { geometry = HostPath(svg: data) }
                else { geometry = values[PathContract.commands].flatMap { HostPath(numbers: $0) } }
                draw(view, values, .path((geometry?.arcsAsCubics ?? []).flatMap(\.numbers),
                    evenOdd: (values[ShapeContract.fillRule] ?? .nonzero) == .evenOdd), local: true)
            }
        }
    }

    /// What every shape takes whole.
    private static let shapeMembers: [any ContractMember] = [
        ShapeContract.fill, ShapeContract.stroke, ShapeContract.strokeWidth,
        ShapeContract.strokeDashPattern, ShapeContract.strokeDashOffset,
        ShapeContract.strokeLineCap, ShapeContract.strokeLineJoin, ShapeContract.strokeMiterLimit,
        ShapeContract.aspect, ShapeContract.renderTransform, ShapeContract.fillRule, ShapeContract.strokeDashInPathUnits, ShapeContract.strokePhaseInPathUnits,
    ]

    private static func draw<Realized: ElementContract>(
        _ view: AndroidShapeView, _ values: ElementValues<Realized>, _ geometry: AndroidShapeView.Geometry, local: Bool = false
    ) {
        let transform = values[ShapeContract.renderTransform]?.propValue.values?.compactMap(\.number)
        view.draw(
            geometry,
            fill: values[ShapeContract.fill]?.propValue,
            stroke: values[ShapeContract.stroke]?.propValue,
            strokeWidth: values[ShapeContract.strokeWidth] ?? 1,
            dashes: (values[ShapeContract.strokeDashPattern] ?? []).map {
                values[ShapeContract.strokeDashInPathUnits] == true ? $0 / max(0.000001, values[ShapeContract.strokeWidth] ?? 1) : $0
            },
            dashOffset: (values[ShapeContract.strokeDashOffset] ?? 0)
                / (values[ShapeContract.strokePhaseInPathUnits] == true ? max(0.000001, values[ShapeContract.strokeWidth] ?? 1) : 1),
            cap: values[ShapeContract.strokeLineCap]?.rawValue ?? 0,
            join: values[ShapeContract.strokeLineJoin]?.rawValue ?? 0,
            miterLimit: values[ShapeContract.strokeMiterLimit] ?? 10,
            aspect: values[ShapeContract.aspect]?.rawValue ?? (local ? nil : 0),
            transform: transform.flatMap { $0.count == 6 && $0.allSatisfy(\.isFinite) ? $0 : nil })
    }
}
