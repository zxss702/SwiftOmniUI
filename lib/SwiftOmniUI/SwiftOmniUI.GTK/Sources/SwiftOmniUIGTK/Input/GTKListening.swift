//
//  GTKListening.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/1.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIGTK

/// One view's listening: a GTK controller for each kind of input the view listens for, and what each remembers of
/// the press it follows. The widget owns the controllers; their signals name the view by its number.
/// Design: docs/design/platforms/gtk/input.md
@MainActor
final class GTKListening {
    private let widget: GTKWidget
    private let number: Int64

    /// What the view listens for.
    private(set) var hearing: Hearing = []

    /// The controllers hung on the widget for each kind of input.
    private(set) var controllers: [Hearing: [OpaquePointer]] = [:]

    /// Where the press a tap follows went down, and whether it has since moved too far to be a tap.
    private var tapFrom = Point(x: 0, y: 0)
    private var tapMoved = false

    /// Where the pointer's press went down in the view.
    private var pointerFrom = Point(x: 0, y: 0)

    /// The press dragged, by the host layer's rule: where it went down on the window, and whether it became a drag.
    private var dragFrom = Point(x: 0, y: 0)
    private var drag = DragRecognition(distance: .eachAxis(x: 0, y: 0))

    /// The scale the pinch last said, since it began.
    private var pinch = PinchStep()

    init(widget: GTKWidget, number: Int64) {
        self.widget = widget
        self.number = number
    }

    /// Listens for what `hearing` names: a kind newly asked for gets its controllers, one no longer asked for loses
    /// them.
    func listen(for hearing: Hearing) {
        for kind in Hearing.kinds where hearing.contains(kind) != self.hearing.contains(kind) {
            if hearing.contains(kind) {
                let made = makeControllers(for: kind)
                for controller in made { gtk_widget_add_controller(widget, controller) }
                controllers[kind] = made
            } else {
                for controller in controllers[kind] ?? [] { gtk_widget_remove_controller(widget, controller) }
                controllers[kind] = nil
            }
        }
        self.hearing = hearing
        if let pan = controllers[.drags]?.first, let press = controllers[.pointer]?.last {
            gtk_gesture_group(pan, press)
        }
    }

    private func tell(_ heard: HeardInput) {
        GTKView.find(number)?.heard(heard)
    }

    private func makeControllers(for kind: Hearing) -> [OpaquePointer] {
        switch kind {
        case .taps: [makeTaps()]
        case .pointer: makePointer()
        case .drags: [makeDrag()]
        case .pinches: [makePinch()]
        case .scroll: [makeScroll()]
        default: []
        }
    }

    // MARK: - Scroll

    private func makeScroll() -> OpaquePointer {
        let scroll = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES)!
        gtk_event_controller_set_propagation_phase(scroll, GTK_PHASE_BUBBLE)
        connectAnswering(UnsafeMutableRawPointer(scroll), "scroll", number: number) { (controller, x, y, data) -> gboolean in
            guard let controller, x.isFinite, y.isFinite, x != 0 || y != 0 else { return 0 }
            let unit = gtk_event_controller_scroll_get_unit(OpaquePointer(controller))
            let scale: Double = unit == GDK_SCROLL_UNIT_WHEEL ? 40 : 1
            GTKListening.tell(.scroll(Point(x: x * scale, y: y * scale)), to: viewNumber(data))
            return 1
        }
        return scroll
    }

    // MARK: - Taps

    private func makeTaps() -> OpaquePointer {
        let click = gtk_gesture_click_new()!
        gtk_gesture_single_set_button(click, guint(GDK_BUTTON_PRIMARY))
        connectSignal(UnsafeMutableRawPointer(click), "pressed", number: number) { _, _, x, y, data in
            let number = viewNumber(data)
            MainActor.assumeIsolated { GTKListening.find(number)?.tapPressed(at: Point(x: x, y: y)) }
        }
        connectSignal(UnsafeMutableRawPointer(click), "stopped", number: number) { gesture, data in
            let number = viewNumber(data)
            nonisolated(unsafe) let gesture = gesture
            MainActor.assumeIsolated { GTKListening.find(number)?.tapStopped(at: GTKListening.point(of: gesture)) }
        }
        connectSignal(UnsafeMutableRawPointer(click), "released", number: number) { gesture, run, x, y, data in
            let number = viewNumber(data)
            nonisolated(unsafe) let gesture = gesture
            MainActor.assumeIsolated {
                GTKListening.find(number)?.tapReleased(OpaquePointer(gesture), run: Int(run), at: Point(x: x, y: y))
            }
        }
        return click
    }

    func tapPressed(at point: Point) {
        tapFrom = point
        tapMoved = false
    }

    /// GTK stopped counting the press as a click - it moved past the drag threshold, or it is held past the
    /// double-click time; only a press that moved is no tap.
    /// Design: docs/design/platforms/gtk/input.md#taps
    func tapStopped(at point: Point?) {
        guard let point else { return }
        if dragDistance.isPassed(by: Point(x: point.x - tapFrom.x, y: point.y - tapFrom.y)) { tapMoved = true }
    }

    /// A press let go: a tap where it has not moved and is let go over the view, claimed so no view around it
    /// answers it too.
    func tapReleased(_ gesture: OpaquePointer?, run: Int, at point: Point) {
        defer { tapMoved = false }
        guard !tapMoved, gtk_widget_contains(widget, point.x, point.y) != 0 else { return }

        if let gesture { gtk_gesture_set_state(gesture, GTK_EVENT_SEQUENCE_CLAIMED) }
        tell(.tap(run: run))
    }

    // MARK: - The pointer

    private func makePointer() -> [OpaquePointer] {
        let motion = gtk_event_controller_motion_new()!
        connectSignal(UnsafeMutableRawPointer(motion), "enter", number: number) { _, x, y, data in
            GTKListening.tell(.pointer(.pointerEntered, Point(x: x, y: y)), to: viewNumber(data))
        }
        connectSignal(UnsafeMutableRawPointer(motion), "motion", number: number) { _, x, y, data in
            GTKListening.tell(.pointer(.pointerMoved, Point(x: x, y: y)), to: viewNumber(data))
        }
        connectSignal(UnsafeMutableRawPointer(motion), "leave", number: number) { _, data in
            GTKListening.tell(.pointer(.pointerExited, Point(x: 0, y: 0)), to: viewNumber(data))
        }

        // Any button's press, followed to its end however far it goes.
        let press = gtk_gesture_drag_new()!
        gtk_gesture_single_set_button(press, 0)
        connectSignal(UnsafeMutableRawPointer(press), "drag-begin", number: number) { _, x, y, data in
            let number = viewNumber(data)
            MainActor.assumeIsolated { GTKListening.find(number)?.pointerPressed(at: Point(x: x, y: y)) }
        }
        connectSignal(UnsafeMutableRawPointer(press), "drag-end", number: number) { _, x, y, data in
            let number = viewNumber(data)
            MainActor.assumeIsolated { GTKListening.find(number)?.pointerReleased(moved: Point(x: x, y: y)) }
        }
        return [motion, press]
    }

    private func pointerPressed(at point: Point) {
        pointerFrom = point
        tell(.pointer(.pointerPressed, point))
    }

    private func pointerReleased(moved: Point) {
        tell(.pointer(.pointerReleased, Point(x: pointerFrom.x + moved.x, y: pointerFrom.y + moved.y)))
    }

    // MARK: - A press dragged

    private func makeDrag() -> OpaquePointer {
        let drag = gtk_gesture_drag_new()!
        connectSignal(UnsafeMutableRawPointer(drag), "drag-begin", number: number) { (gesture, _: Double, _: Double, data) in
            let number = viewNumber(data)
            nonisolated(unsafe) let gesture = gesture
            MainActor.assumeIsolated { GTKListening.find(number)?.dragBegan(OpaquePointer(gesture)) }
        }
        connectSignal(UnsafeMutableRawPointer(drag), "drag-update", number: number) { gesture, x, y, data in
            let number = viewNumber(data)
            nonisolated(unsafe) let gesture = gesture
            MainActor.assumeIsolated {
                GTKListening.find(number)?.dragUpdated(OpaquePointer(gesture), offset: Point(x: x, y: y))
            }
        }
        connectSignal(UnsafeMutableRawPointer(drag), "drag-end", number: number) { (gesture, _: Double, _: Double, data) in
            let number = viewNumber(data)
            nonisolated(unsafe) let gesture = gesture
            MainActor.assumeIsolated { GTKListening.find(number)?.dragEnded(OpaquePointer(gesture)) }
        }
        return drag
    }

    private func dragBegan(_ gesture: OpaquePointer?) {
        drag = DragRecognition(distance: dragDistance)
        if let gesture, let event = gtk_event_controller_get_current_event(gesture),
           gdk_event_get_event_type(event) == GDK_TOUCH_BEGIN,
           GTKView.find(number)?.selectionInteraction != nil {
            gtk_gesture_set_state(gesture, GTK_EVENT_SEQUENCE_DENIED)
            return
        }
        dragFrom = Self.onWindow(gesture) ?? Point(x: 0, y: 0)
        drag.pressed(at: dragFrom)
    }

    /// The press moved: measured on the window, which the view it moves does not move; past the drag threshold it
    /// is a drag, claimed so its press is no tap and no view around it drags too.
    /// Design: docs/design/platforms/gtk/input.md#a-press-dragged
    private func dragUpdated(_ gesture: OpaquePointer?, offset: Point) {
        let point = Self.onWindow(gesture) ?? Point(x: dragFrom.x + offset.x, y: dragFrom.y + offset.y)
        let wasDragging = drag.isDragging
        let heard = drag.moved(to: point)
        if drag.isDragging, !wasDragging, let gesture { gtk_gesture_set_state(gesture, GTK_EVENT_SEQUENCE_CLAIMED) }
        for each in heard { tell(each) }
    }

    /// The press ended: a drag it became ends with it - let go, or cancelled.
    private func dragEnded(_ gesture: OpaquePointer?) {
        guard drag.isDragging else {
            _ = drag.ended(letGo: true)
            return
        }

        var letGo = true
        if let gesture, let last = gtk_gesture_get_last_event(gesture, gtk_gesture_single_get_current_sequence(gesture)) {
            let type = gdk_event_get_event_type(last)
            letGo = type == GDK_BUTTON_RELEASE || type == GDK_TOUCH_END
        }
        if let end = drag.ended(letGo: letGo) { tell(end) }
    }

    // MARK: - A pinch

    private func makePinch() -> OpaquePointer {
        let zoom = gtk_gesture_zoom_new()!
        connectSignal(UnsafeMutableRawPointer(zoom), "begin", number: number) { (gesture, _: UnsafeMutableRawPointer?, data) in
            let number = viewNumber(data)
            nonisolated(unsafe) let gesture = gesture
            MainActor.assumeIsolated { GTKListening.find(number)?.pinched(OpaquePointer(gesture), phase: .started, scale: 1) }
        }
        connectSignal(UnsafeMutableRawPointer(zoom), "scale-changed", number: number) { (gesture, scale: Double, data) in
            let number = viewNumber(data)
            nonisolated(unsafe) let gesture = gesture
            MainActor.assumeIsolated {
                GTKListening.find(number)?.pinched(OpaquePointer(gesture), phase: .running, scale: scale)
            }
        }
        connectSignal(UnsafeMutableRawPointer(zoom), "end", number: number) { (gesture, _: UnsafeMutableRawPointer?, data) in
            let number = viewNumber(data)
            nonisolated(unsafe) let gesture = gesture
            MainActor.assumeIsolated { GTKListening.find(number)?.pinched(OpaquePointer(gesture), phase: .completed, scale: 1) }
        }
        return zoom
    }

    /// A pinch's step: its scale since the last, and where, as shares of the view's size. Begun, it is claimed,
    /// so no scroller around the view pans with its fingers.
    private func pinched(_ gesture: OpaquePointer?, phase: GesturePhase, scale: Double) {
        if phase == .started, let gesture { gtk_gesture_set_state(gesture, GTK_EVENT_SEQUENCE_CLAIMED) }
        let step = pinch.step(phase, scale: scale)

        var x = 0.0
        var y = 0.0
        let center: Point? = if let gesture, gtk_gesture_is_active(gesture) != 0,
                                gtk_gesture_get_bounding_box_center(gesture, &x, &y) != 0 { Point(x: x, y: y) } else { nil }
        let at = PinchStep.share(
            of: center, width: Double(gtk_widget_get_width(widget)), height: Double(gtk_widget_get_height(widget)))
        tell(.pinch(phase, scale: step, at: at))
    }

    // MARK: - Measures

    /// GTK's drag threshold, across and down alike, which its own click measures too.
    private var dragDistance: DragRecognition.Distance {
        let threshold = Self.dragThreshold(of: widget)
        return .eachAxis(x: threshold, y: threshold)
    }

    private static func dragThreshold(of widget: GTKWidget) -> Double {
        var value = GValue()
        g_value_init(&value, g_type_from_name("gint"))
        defer { g_value_unset(&value) }
        g_object_get_property(
            UnsafeMutablePointer<GObject>(gtk_widget_get_settings(widget)), "gtk-dnd-drag-threshold", &value)
        return Double(g_value_get_int(&value))
    }

    /// Where the event a controller handles is, on its window.
    private static func onWindow(_ controller: OpaquePointer?) -> Point? {
        guard let controller, let widget = gtk_event_controller_get_widget(controller),
              let root = gtk_widget_get_root(widget).map(GTKWidget.init) else { return nil }
        var x = 0.0, y = 0.0
        // Gesture coordinates belong to the controller's widget. A GDK
        // event's position belongs to its surface, which is not GtkRoot's
        // coordinate space (client decorations and popovers have transforms).
        guard gtk_gesture_get_point(controller, gtk_gesture_single_get_current_sequence(controller), &x, &y) != 0 else { return nil }
        var input = graphene_point_t(x: Float(x), y: Float(y)), output = graphene_point_t()
        guard gtk_widget_compute_point(widget, root, &input, &output) != 0 else { return nil }
        return Point(Double(output.x), Double(output.y))
    }

    /// Where the press a gesture follows is now, in its widget; nil while it follows none.
    nonisolated private static func point(of gesture: UnsafeMutableRawPointer?) -> Point? {
        guard let gesture else { return nil }
        let single = OpaquePointer(gesture)
        var x = 0.0
        var y = 0.0
        guard gtk_gesture_get_point(single, gtk_gesture_single_get_current_sequence(single), &x, &y) != 0
        else { return nil }
        return Point(x: x, y: y)
    }

    private static func find(_ number: Int64) -> GTKListening? {
        GTKView.find(number)?.listening
    }

    nonisolated private static func tell(_ heard: HeardInput, to number: Int64) {
        MainActor.assumeIsolated { GTKView.find(number)?.heard(heard) }
    }
}
