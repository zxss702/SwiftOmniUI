//
//  GTKDisplayListRenderer.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/5.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIGTK

/// Replays a platform-agnostic `SwiftOmniUIHost.DisplayList` into a GTK4
/// `GtkSnapshot` (`GskRenderNode` + Pango), giving Linux GTK4 full parity
/// with WinUI's Direct2D/DirectWrite GPU `DisplayLayer`.
@MainActor
enum GTKDisplayListRenderer {
    static func render(_ list: DisplayList, into snapshot: OpaquePointer, widget: GTKWidget) {
        guard !list.isEmpty else { return }
        var clipDepth = 0
        for item in list.items {
            switch item {
            case .roundedRect(let rect, let tl, let tr, let br, let bl, let fill, let stroke, let strokeWidth, let opacity):
                guard opacity > 0, rect.width > 0, rect.height > 0 else { continue }
                withOpacity(opacity, snapshot: snapshot) {
                    let bounds = grapheneRect(rect)
                    let rrect = roundedRect(bounds, tl: tl, tr: tr, br: br, bl: bl)
                    if fill.drawsInk {
                        var clip = rrect
                        gtk_snapshot_push_rounded_clip(snapshot, &clip)
                        paintBrush(fill, into: snapshot, bounds: bounds)
                        gtk_snapshot_pop(snapshot)
                    }
                    if stroke.drawsInk && strokeWidth > 0 {
                        let half = strokeWidth * 0.5
                        let insetRect = Rect(
                            x: rect.x + half, y: rect.y + half,
                            width: max(0, rect.width - strokeWidth), height: max(0, rect.height - strokeWidth))
                        var insetRRect = roundedRect(
                            grapheneRect(insetRect),
                            tl: max(0, tl - half), tr: max(0, tr - half),
                            br: max(0, br - half), bl: max(0, bl - half))
                        let builder = gsk_path_builder_new()
                        gsk_path_builder_add_rounded_rect(builder, &insetRRect)
                        if let path = gsk_path_builder_free_to_path(builder) {
                            defer { gsk_path_unref(path) }
                            let gskStroke = gsk_stroke_new(Float(strokeWidth))
                            defer { gsk_stroke_free(gskStroke) }
                            gtk_snapshot_push_stroke(snapshot, path, gskStroke)
                            paintBrush(stroke, into: snapshot, bounds: bounds)
                            gtk_snapshot_pop(snapshot)
                        }
                    }
                }

            case .ellipse(let rect, let fill, let stroke, let strokeWidth, let opacity):
                guard opacity > 0, rect.width > 0, rect.height > 0 else { continue }
                withOpacity(opacity, snapshot: snapshot) {
                    let bounds = grapheneRect(rect)
                    let rx = rect.width * 0.5
                    let ry = rect.height * 0.5
                    if fill.drawsInk {
                        var oval = roundedRect(bounds, rx: rx, ry: ry)
                        gtk_snapshot_push_rounded_clip(snapshot, &oval)
                        paintBrush(fill, into: snapshot, bounds: bounds)
                        gtk_snapshot_pop(snapshot)
                    }
                    if stroke.drawsInk && strokeWidth > 0 {
                        let half = strokeWidth * 0.5
                        let insetRect = Rect(
                            x: rect.x + half, y: rect.y + half,
                            width: max(0, rect.width - strokeWidth), height: max(0, rect.height - strokeWidth))
                        var oval = roundedRect(grapheneRect(insetRect), rx: max(0, rx - half), ry: max(0, ry - half))
                        let builder = gsk_path_builder_new()
                        gsk_path_builder_add_rounded_rect(builder, &oval)
                        if let path = gsk_path_builder_free_to_path(builder) {
                            defer { gsk_path_unref(path) }
                            let gskStroke = gsk_stroke_new(Float(strokeWidth))
                            defer { gsk_stroke_free(gskStroke) }
                            gtk_snapshot_push_stroke(snapshot, path, gskStroke)
                            paintBrush(stroke, into: snapshot, bounds: bounds)
                            gtk_snapshot_pop(snapshot)
                        }
                    }
                }

            case .path(let rect, let commands, let evenOdd, let fill, let stroke, let strokeWidth,
                       let dashes, let dashOffset, let cap, let join, let miter, let opacity):
                guard opacity > 0, !commands.isEmpty else { continue }
                withOpacity(opacity, snapshot: snapshot) {
                    let path = GTKShapeView.build(commands, moved: [1, 0, 0, 1, rect.x, rect.y])
                    defer { gsk_path_unref(path) }
                    let bounds = grapheneRect(rect)
                    if fill.drawsInk {
                        gtk_snapshot_push_fill(snapshot, path, evenOdd ? GSK_FILL_RULE_EVEN_ODD : GSK_FILL_RULE_WINDING)
                        paintBrush(fill, into: snapshot, bounds: bounds)
                        gtk_snapshot_pop(snapshot)
                    }
                    if stroke.drawsInk && strokeWidth > 0 {
                        let gskStroke = gsk_stroke_new(Float(strokeWidth))
                        defer { gsk_stroke_free(gskStroke) }
                        gsk_stroke_set_line_cap(gskStroke, cap == 1 ? GSK_LINE_CAP_ROUND : cap == 2 ? GSK_LINE_CAP_SQUARE : GSK_LINE_CAP_BUTT)
                        gsk_stroke_set_line_join(gskStroke, join == 1 ? GSK_LINE_JOIN_ROUND : join == 2 ? GSK_LINE_JOIN_BEVEL : GSK_LINE_JOIN_MITER)
                        gsk_stroke_set_miter_limit(gskStroke, Float(miter))
                        let lengths = ShapeArithmetic.dashLengths(dashes, strokeWidth: strokeWidth).map(Float.init)
                        if lengths.contains(where: { $0 > 0 }) {
                            gsk_stroke_set_dash(gskStroke, lengths, gsize(lengths.count))
                            gsk_stroke_set_dash_offset(gskStroke, Float(dashOffset * strokeWidth))
                        }
                        gtk_snapshot_push_stroke(snapshot, path, gskStroke)
                        paintBrush(stroke, into: snapshot, bounds: bounds)
                        gtk_snapshot_pop(snapshot)
                    }
                }

            case .image(let rect, let filePath, let aspect, _, let opacity):
                guard opacity > 0, !filePath.isEmpty, rect.width > 0, rect.height > 0 else { continue }
                guard let texture = gdk_texture_new_from_filename(filePath, nil) else { continue }
                defer { g_object_unref(UnsafeMutableRawPointer(texture)) }
                withOpacity(opacity, snapshot: snapshot) {
                    let tw = Double(gdk_texture_get_width(texture))
                    let th = Double(gdk_texture_get_height(texture))
                    var dest = grapheneRect(rect)
                    if aspect == 0, tw > 0, th > 0 {
                        let scale = min(rect.width / tw, rect.height / th)
                        let dw = tw * scale, dh = th * scale
                        dest = grapheneRect(Rect(
                            x: rect.x + (rect.width - dw) * 0.5,
                            y: rect.y + (rect.height - dh) * 0.5,
                            width: dw, height: dh))
                    } else if aspect == 3, tw > 0, th > 0 {
                        dest = grapheneRect(Rect(
                            x: rect.x + (rect.width - tw) * 0.5,
                            y: rect.y + (rect.height - th) * 0.5,
                            width: tw, height: th))
                    }
                    gtk_snapshot_append_texture(snapshot, texture, &dest)
                }

            case .symbol(let rect, let glyph, let fontSize, let weight, let tint, let opacity):
                guard opacity > 0, !glyph.isEmpty, rect.width > 0, rect.height > 0 else { continue }
                renderTextRuns(
                    [DisplayTextRun(text: glyph)],
                    in: rect, alignment: 1, lineLimit: 1,
                    defaultColor: tint, defaultFontSize: fontSize, defaultFontWeight: weight,
                    defaultItalic: false, defaultFontFamily: "", opacity: opacity,
                    snapshot: snapshot, widget: widget)

            case .text(let rect, let runs, let alignment, let lineLimit, _, _, _,
                       let defaultColor, let defaultFontSize, let defaultFontWeight,
                       let defaultItalic, let defaultFontFamily, let opacity):
                guard opacity > 0, !runs.isEmpty, rect.width > 0, rect.height > 0 else { continue }
                renderTextRuns(
                    runs, in: rect, alignment: alignment, lineLimit: lineLimit,
                    defaultColor: defaultColor, defaultFontSize: defaultFontSize,
                    defaultFontWeight: defaultFontWeight, defaultItalic: defaultItalic,
                    defaultFontFamily: defaultFontFamily, opacity: opacity,
                    snapshot: snapshot, widget: widget)

            case .pushClip(let rect, let radius):
                var clip = roundedRect(grapheneRect(rect), tl: radius, tr: radius, br: radius, bl: radius)
                gtk_snapshot_push_rounded_clip(snapshot, &clip)
                clipDepth += 1

            case .popClip:
                if clipDepth > 0 {
                    gtk_snapshot_pop(snapshot)
                    clipDepth -= 1
                }

            case .pushOpacity(_, let opacity):
                gtk_snapshot_push_opacity(snapshot, opacity)
                clipDepth += 1

            case .popOpacity:
                if clipDepth > 0 {
                    gtk_snapshot_pop(snapshot)
                    clipDepth -= 1
                }

            case .pushTransform(let cx, let cy, let sx, let sy, let rotation):
                gtk_snapshot_save(snapshot)
                var center = graphene_point_t(x: Float(cx), y: Float(cy))
                var negCenter = graphene_point_t(x: Float(-cx), y: Float(-cy))
                gtk_snapshot_translate(snapshot, &center)
                if rotation != 0 { gtk_snapshot_rotate(snapshot, Float(rotation)) }
                if sx != 1 || sy != 1 { gtk_snapshot_scale(snapshot, Float(sx), Float(sy)) }
                gtk_snapshot_translate(snapshot, &negCenter)

            case .popTransform:
                gtk_snapshot_restore(snapshot)
            }
        }
        while clipDepth > 0 {
            gtk_snapshot_pop(snapshot)
            clipDepth -= 1
        }
    }

    private static func withOpacity(_ opacity: Double, snapshot: OpaquePointer, _ body: () -> Void) {
        if opacity < 1 {
            gtk_snapshot_push_opacity(snapshot, opacity)
            body()
            gtk_snapshot_pop(snapshot)
        } else {
            body()
        }
    }

    private static func grapheneRect(_ rect: Rect) -> graphene_rect_t {
        graphene_rect_t(
            origin: graphene_point_t(x: Float(rect.x), y: Float(rect.y)),
            size: graphene_size_t(width: Float(max(0, rect.width)), height: Float(max(0, rect.height))))
    }

    private static func roundedRect(_ bounds: graphene_rect_t, tl: Double, tr: Double, br: Double, bl: Double) -> GskRoundedRect {
        let maxR = Double(min(bounds.size.width, bounds.size.height)) * 0.5
        func corner(_ r: Double) -> graphene_size_t {
            let clamped = Float(min(max(0, r), maxR))
            return graphene_size_t(width: clamped, height: clamped)
        }
        return GskRoundedRect(bounds: bounds, corner: (corner(tl), corner(tr), corner(br), corner(bl)))
    }

    private static func roundedRect(_ bounds: graphene_rect_t, rx: Double, ry: Double) -> GskRoundedRect {
        let c = graphene_size_t(width: Float(max(0, rx)), height: Float(max(0, ry)))
        return GskRoundedRect(bounds: bounds, corner: (c, c, c, c))
    }

    private static func rgba(_ argb: UInt32) -> GdkRGBA {
        GdkRGBA(
            red: Float((argb >> 16) & 0xFF) / 255,
            green: Float((argb >> 8) & 0xFF) / 255,
            blue: Float(argb & 0xFF) / 255,
            alpha: Float((argb >> 24) & 0xFF) / 255)
    }

    private static func paintBrush(_ brush: DisplayBrush, into snapshot: OpaquePointer, bounds: graphene_rect_t) {
        var bounds = bounds
        let (x, y) = (Double(bounds.origin.x), Double(bounds.origin.y))
        let (w, h) = (Double(bounds.size.width), Double(bounds.size.height))
        switch brush {
        case .none:
            return
        case .solid(let argb):
            var color = rgba(argb)
            gtk_snapshot_append_color(snapshot, &color, &bounds)
        case .linear(let sx, let sy, let ex, let ey, let stops):
            guard !stops.isEmpty else { return }
            var start = graphene_point_t(x: Float(x + sx * w), y: Float(y + sy * h))
            var end = graphene_point_t(x: Float(x + ex * w), y: Float(y + ey * h))
            let native = stops.map { GskColorStop(offset: Float($0.offset), color: rgba($0.argb)) }
            native.withUnsafeBufferPointer {
                gtk_snapshot_append_linear_gradient(snapshot, &bounds, &start, &end, $0.baseAddress, gsize($0.count))
            }
        case .radial(let cx, let cy, let rx, let ry, let stops):
            guard !stops.isEmpty else { return }
            var center = graphene_point_t(x: Float(x + cx * w), y: Float(y + cy * h))
            let hr = max(Float(rx * w), .ulpOfOne)
            let vr = max(Float(ry * h), .ulpOfOne)
            let native = stops.map { GskColorStop(offset: Float($0.offset), color: rgba($0.argb)) }
            native.withUnsafeBufferPointer {
                gtk_snapshot_append_radial_gradient(snapshot, &bounds, &center, hr, vr, 0, 1, $0.baseAddress, gsize($0.count))
            }
        }
    }

    private static func renderTextRuns(
        _ runs: [DisplayTextRun],
        in rect: Rect,
        alignment: Int32,
        lineLimit: Int32,
        defaultColor: UInt32,
        defaultFontSize: Double,
        defaultFontWeight: Int32,
        defaultItalic: Bool,
        defaultFontFamily: String,
        opacity: Double,
        snapshot: OpaquePointer,
        widget: GTKWidget
    ) {
        guard let context = gtk_widget_get_pango_context(widget),
              let layout = pango_layout_new(context) else { return }
        defer { g_object_unref(UnsafeMutableRawPointer(layout)) }

        let desc = pango_font_description_new()
        defer { pango_font_description_free(desc) }
        if !defaultFontFamily.isEmpty {
            pango_font_description_set_family(desc, defaultFontFamily)
        }
        pango_font_description_set_absolute_size(desc, max(1, defaultFontSize) * Double(PANGO_SCALE))
        pango_font_description_set_weight(desc, PangoWeight(UInt32(max(100, min(1000, defaultFontWeight)))))
        if defaultItalic { pango_font_description_set_style(desc, PANGO_STYLE_ITALIC) }
        pango_layout_set_font_description(layout, desc)
        pango_layout_set_width(layout, Int32(rect.width * Double(PANGO_SCALE)))
        pango_layout_set_alignment(layout, alignment == 1 ? PANGO_ALIGN_CENTER : alignment == 2 ? PANGO_ALIGN_RIGHT : PANGO_ALIGN_LEFT)
        if lineLimit == 1 {
            pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END)
        } else {
            pango_layout_set_wrap(layout, PANGO_WRAP_WORD_CHAR)
        }

        var full = ""
        let attrs = pango_attr_list_new()
        defer { pango_attr_list_unref(attrs) }
        var byteOffset: UInt32 = 0
        for run in runs {
            let start = byteOffset
            let byteLen = UInt32(run.text.utf8.count)
            full += run.text
            byteOffset += byteLen
            guard byteLen > 0 else { continue }
            if let c = run.color {
                let r = UInt16(((c >> 16) & 0xFF) * 257)
                let g = UInt16(((c >> 8) & 0xFF) * 257)
                let b = UInt16((c & 0xFF) * 257)
                if let attr = pango_attr_foreground_new(r, g, b) {
                    attr.pointee.start_index = start
                    attr.pointee.end_index = byteOffset
                    pango_attr_list_insert(attrs, attr)
                }
            }
            if let bg = run.background {
                let r = UInt16(((bg >> 16) & 0xFF) * 257)
                let g = UInt16(((bg >> 8) & 0xFF) * 257)
                let b = UInt16((bg & 0xFF) * 257)
                if let attr = pango_attr_background_new(r, g, b) {
                    attr.pointee.start_index = start
                    attr.pointee.end_index = byteOffset
                    pango_attr_list_insert(attrs, attr)
                }
            }
            if run.underline, let attr = pango_attr_underline_new(PANGO_UNDERLINE_SINGLE) {
                attr.pointee.start_index = start
                attr.pointee.end_index = byteOffset
                pango_attr_list_insert(attrs, attr)
            }
            if run.strikethrough, let attr = pango_attr_strikethrough_new(1) {
                attr.pointee.start_index = start
                attr.pointee.end_index = byteOffset
                pango_attr_list_insert(attrs, attr)
            }
        }
        pango_layout_set_text(layout, full, Int32(full.utf8.count))
        pango_layout_set_attributes(layout, attrs)

        var color = defaultColor != 0 ? rgba(defaultColor) : GdkRGBA(red: 0, green: 0, blue: 0, alpha: 1)
        if defaultColor == 0 {
            gtk_widget_get_color(widget, &color)
        }
        withOpacity(opacity, snapshot: snapshot) {
            gtk_snapshot_save(snapshot)
            var origin = graphene_point_t(x: Float(rect.x), y: Float(rect.y))
            gtk_snapshot_translate(snapshot, &origin)
            gtk_snapshot_append_layout(snapshot, layout, &color)
            gtk_snapshot_restore(snapshot)
        }
    }
}
