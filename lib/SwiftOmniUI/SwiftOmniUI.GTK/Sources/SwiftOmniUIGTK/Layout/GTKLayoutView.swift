//
//  GTKLayoutView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/1.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIGTK

/// A SwiftOmniUI layout over a panel: GTK asks it to measure and allocate, and the core's arithmetic answers; it draws
/// its own box behind its children.
/// Design: docs/design/platforms/gtk/layout.md#a-layout-is-a-panel
@MainActor
class GTKLayoutView: GTKPanelView {
    /// The sizes measured since GTK last asked, by the width offered.
    let measurements = MeasurementCache()

    /// The children, in order.
    private(set) var items: [GTKLayoutItem] = []

    /// The direction the children are laid out in, the element's; a turn lays them out again.
    var direction = LayoutDirection.leftToRight {
        didSet { if direction != oldValue { invalidateMeasurements() } }
    }

    /// The layout's own box: what fills it, its outline, its shape and whether it cuts what it shows.
    struct Box: Equatable {
        var fill = GTKBrush.none
        var stroke = GTKBrush.none
        var width = 0.0
        var outline = ContainerShape.rectangle
        var clips = false
    }

    /// The box as the element says it.
    private(set) var box = Box()
    private var clipCommands: [Double]?
    private var clipPath: OpaquePointer?
    private var clipEvenOdd = false

    isolated deinit { if let clipPath { gsk_path_unref(clipPath) } }

    func setPathClip(_ commands: [Double]?, evenOdd: Bool) {
        guard commands != clipCommands || evenOdd != clipEvenOdd else { return }
        if commands != clipCommands {
            if let clipPath { gsk_path_unref(clipPath) }
            clipPath = commands.map { GTKShapeView.build($0, moved: [1, 0, 0, 1, 0, 0]) }
            clipCommands = commands
        }
        clipEvenOdd = evenOdd
        gtk_widget_queue_draw(widget)
    }

    /// The views the panel holds, in the order it draws them, back to front.
    private var held: [GTKView] = []
    private(set) var allocatedBounds = Rect(0, 0, 0, 0)

    /// Puts `items` in the panel, in order, where they differ from the children it holds; whether they did.
    @discardableResult
    func setItems(_ items: [GTKLayoutItem]) -> Bool {
        guard items.count != self.items.count
            || !zip(items, self.items).allSatisfy({ $0.arranges(like: $1) })
        else { return false }

        self.items = items
        for item in items { item.view.placingLayout = self }
        setChildren(heldViews())
        invalidateMeasurements()
        return true
    }

    /// The views the panel holds, in the order it draws them: every child's, unless a layout orders them.
    func heldViews() -> [GTKView] {
        items.map(\.view)
    }

    /// What fills the box: a colour or a brush; nil for nothing.
    func setBackground(_ value: HostValue?) {
        let next = GTKBrush(value)
        guard box.fill != next else { return }
        box.fill = next
        gtk_widget_queue_draw(widget)
    }

    /// The box's outline, its shape, and whether it cuts what the layout shows to that shape.
    func setOutline(stroke: HostValue?, width: Double?, shape: HostValue?, clips: Bool) {
        let nextStroke = GTKBrush(stroke)
        let nextWidth = BoxArithmetic.outlineWidth(stroke: stroke, width: width)
        let nextOutline = BoxArithmetic.outline(shape)
        guard box.stroke != nextStroke || box.width != nextWidth || box.outline != nextOutline || box.clips != clips else {
            return
        }
        let clipsChanged = box.clips != clips
        box.stroke = nextStroke
        box.width = nextWidth
        box.outline = nextOutline
        box.clips = clips
        if clipsChanged {
            gtk_widget_set_overflow(widget, clips ? GTK_OVERFLOW_HIDDEN : GTK_OVERFLOW_VISIBLE)
        }
        gtk_widget_queue_draw(widget)
    }

    /// Draws the box - the fill inside the outline, the outline's stroke inside its edge - then the children, cut to
    /// the outline where the box clips.
    /// Design: docs/design/platforms/gtk/drawing.md#a-layouts-box
    override func draw(_ snapshot: OpaquePointer, width: Double, height: Double) {
        if let clipPath {
            gtk_snapshot_push_fill(snapshot, clipPath, clipEvenOdd ? GSK_FILL_RULE_EVEN_ODD : GSK_FILL_RULE_WINDING)
        }
        defer { if clipPath != nil { gtk_snapshot_pop(snapshot) } }
        let room = backgroundBounds(in: Rect(0, 0, width, height))
        let bounds = graphene_rect_t(
            origin: graphene_point_t(x: Float(room.x), y: Float(room.y)),
            size: graphene_size_t(width: Float(room.width), height: Float(room.height)))
        var outline = box.outline.rounded(bounds)
        let rounded = box.outline != .rectangle

        drawContent(snapshot, clip: box.clips ? outline : nil) {
            if box.fill != .none {
                if rounded { gtk_snapshot_push_rounded_clip(snapshot, &outline) }
                box.fill.paint(snapshot, bounds)
                if rounded { gtk_snapshot_pop(snapshot) }
            }
            if box.width > 0, let color = box.stroke.firstColor {
                var widths: [Float] = Array(repeating: Float(box.width), count: 4)
                var colors: [GdkRGBA] = Array(repeating: color, count: 4)
                gtk_snapshot_append_border(snapshot, &outline, &widths, &colors)
            }
        }
    }

    /// What the layout draws inside its box - its children, unless a layout
    /// draws them its own way.
    func drawContent(_ snapshot: OpaquePointer, clip: GskRoundedRect?, backdrop: () -> Void) {
        drawChildren(snapshot, clip: clip, backdrop: backdrop)
    }

    /// Holds `views` in the panel in this order, the one it draws them in.
    var allowsNativeSafeBars = false

    func setChildren(_ proposed: [GTKView]) {
        let views = allowsNativeSafeBars ? proposed : proposed.filter { $0.nativeSafeBarOwner == nil }
        guard views.count != held.count || !zip(views, held).allSatisfy({ $0 === $1 }) else { return }

        if !held.isEmpty {
            var keeping = Set<ObjectIdentifier>(minimumCapacity: views.count)
            for view in views { keeping.insert(ObjectIdentifier(view)) }
            for gone in held where !keeping.contains(ObjectIdentifier(gone)) && gtk_widget_get_parent(gone.widget) == widget {
                gtk_widget_unparent(gone.widget)
            }
        }
        var previous: GTKWidget?
        for view in views {
            if let parent = gtk_widget_get_parent(view.widget), parent != widget { gtk_widget_unparent(view.widget) }
            gtk_widget_insert_after(view.widget, widget, previous)
            previous = view.widget
        }
        held = views
    }

    /// Forgets the kept sizes and asks GTK to measure again.
    func invalidateMeasurements() {
        forgetMeasurements()
        measurementRevision &+= 1
        gtk_widget_queue_resize(widget)
        // GTK invalidates native requisitions, but our width-keyed arithmetic
        // caches also belong to placing parents, including the scroll document.
        ((self as? GTKScrollDocument)?.scrollView ?? placingLayout)?.invalidateMeasurements()
    }

    /// Forgets the sizes this layout keeps.
    func forgetMeasurements() {
        measurementRevision &+= 1
        measurements.invalidate()
    }

    /// SwiftOmniUI offers layouts a width, even when their unconstrained ideal width is smaller.
    /// Answer that proposal directly from Swift's width-keyed measurement cache without
    /// re-entering GTK's native measure callback (which would recursively re-measure the subtree).
    override func measure(width: Double?, height: Double?) -> LayoutSize {
        if let height, let size = contentSize(width: width, offeredHeight: height) { return size }
        return measurements.size(offering: width) { contentSize(width: width) }
    }

    /// Answers GTK's measure: the natural width across, or the height for the width `forSize`.
    /// When GTK starts a fresh top-down measure pass outside allocation (`across && allocating == 0`),
    /// discard cached arithmetic so CSS/realization changes are reflected; the subsequent height query
    /// and allocation-time clamps reuse the cache in O(1).
    /// The least is nothing: SwiftOmniUI's arithmetic decides what fits.
    /// Design: docs/design/platforms/gtk/layout.md#measured-per-axis
    override func measure(across: Bool, forSize: Int32) -> Double {
        if across, Self.allocating == 0 {
            forgetMeasurements()
        }
        if across {
            return measurements.size(offering: nil) { contentSize(width: nil) }.width
        }
        let offered: Double? = forSize >= 0 ? Double(forSize) : nil
        return measurements.size(offering: offered) { contentSize(width: offered) }.height
    }

    private(set) var arrangementRoom: LayoutSize?

    var shouldArrangeInDestinationRoom: Bool { false }

    private var followsBottomPlacement: Bool {
        var view: GTKView? = self
        while let current = view {
            if current.placementBottom != nil { return true }
            view = current.placingLayout
        }
        return false
    }

    var contextBounds: Rect {
        guard let placed else { return allocatedBounds }
        return Rect(
            x: 0,
            y: 0,
            width: abs(allocatedBounds.width - placed.width) <= 0.51 ? placed.width : allocatedBounds.width,
            height: abs(allocatedBounds.height - placed.height) <= 0.51 ? placed.height : allocatedBounds.height
        )
    }

    func activeArrangementRoom(in bounds: Rect) -> Rect {
        guard let destination = arrangementRoom else { return bounds }
        if abs(destination.width - bounds.width) <= 0.5 && abs(destination.height - bounds.height) <= 0.5 {
            return bounds
        }
        if shouldArrangeInDestinationRoom {
            // A bottom-aligned branch gains space upward as its height animates.
            // Its children can only use the additional room once it is visible.
            let height = followsBottomPlacement ? min(bounds.height, destination.height) : destination.height
            return Rect(0, 0, destination.width, height)
        }
        arrangementRoom = nil
        return bounds
    }

    override func travels(to destination: Rect?) {
        arrangementRoom = destination.map { LayoutSize(width: $0.width, height: $0.height) }
    }

    /// Answers GTK's allocation: places every child in `width` by `height`, inside the allocation.
    override func allocate(width: Double, height: Double) {
        GTKView.allocating += 1
        defer { GTKView.allocating -= 1 }
        allocatedBounds = Rect(0, 0, width, height)
        let room = activeArrangementRoom(in: allocatedBounds)
        arrange(in: room)
        holdDeparting()
    }

    override func safeAreaChanged() {
        super.safeAreaChanged()
        forgetMeasurements()
        if GTKView.allocating > 0 || allocatedBounds.width > 0 || allocatedBounds.height > 0 {
            gtk_widget_queue_allocate(widget)
        }
    }

    /// Stands every child riding its removal transition where it last stood: it takes no room, but GTK
    /// allocates each child it draws in every allocation, and its transition draws over that place.
    func holdDeparting() {
        for item in items where item.departing { item.view.layout(item.view.placedFrame) }
    }

    /// The room the children take for the width offered.
    func contentSize(width: Double?) -> LayoutSize {
        .zero
    }

    /// A layout whose sizing depends on both offered axes can answer this proposal.
    func contentSize(width: Double?, offeredHeight: Double) -> LayoutSize? { nil }

    func backgroundBounds(in bounds: Rect) -> Rect { bounds }

    /// Context inherited by a placed child. Special modifiers override this;
    /// ordinary overlays only inherit the region and reserve no space.
    func context(for child: GTKView, at place: Rect) -> SafeAreaContext {
        layoutSafeArea(in: contextBounds).child(
            in: place, preservingOutsets: child.sourceElement?.observesSafeArea == true)
    }

    /// Places the children in `bounds`.
    func arrange(in bounds: Rect) {}
}
