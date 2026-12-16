//
//  WinUIDriver.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/11/30.
//

import CSwiftOmniUIWinUI
import Foundation
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUIConformance

/// The WinUI host as the conformance suite drives it: each user's act through UI Automation's pattern or the path
/// WinUI's own input takes into the host, and each read from the control itself.
/// Design: docs/design/host/conformance.md#the-driver
@MainActor
final class WinUIDriver: HostDriver {
    let host = "WinUI 3"
    let cannot = [
        "submit on TextField":
            "WinUI raises a text box's KeyDown only from the keyboard; Enter is walked on HelloWorld's field",
    ]
    let platformHasNone = [
        "read growsWithText of TextEditor":
            "an editor's growing is SwiftOmniUI's measuring, which no property of WinUI's holds; its frames prove it",
        "read aspect of Rectangle": "WinUI places a shape's figure itself, and holds no aspect; its drawing proves it",
        "read aspect of Ellipse": "WinUI places a shape's figure itself, and holds no aspect; its drawing proves it",
        "read aspect of Line": "WinUI places a shape's figure itself, and holds no aspect; its drawing proves it",
        "read aspect of Path": "WinUI places a shape's figure itself, and holds no aspect; its drawing proves it",
        "read aspect of Polygon": "WinUI places a shape's figure itself, and holds no aspect; its drawing proves it",
        "read aspect of Polyline": "WinUI places a shape's figure itself, and holds no aspect; its drawing proves it",
        "read renderTransform of Rectangle": "WinUI folds a shape's transform into its figure; its drawing proves it",
        "read renderTransform of Ellipse": "WinUI folds a shape's transform into its figure; its drawing proves it",
        "read renderTransform of Line": "WinUI folds a shape's transform into its figure; its drawing proves it",
        "read renderTransform of Path": "WinUI folds a shape's transform into its figure; its drawing proves it",
        "read renderTransform of Polygon": "WinUI folds a shape's transform into its figure; its drawing proves it",
        "read renderTransform of Polyline": "WinUI folds a shape's transform into its figure; its drawing proves it",
        "read format of TimePicker":
            "WinUI's time picker holds no format: it writes hours and minutes in the user's own clock",
        "read maximumLength of TextField":
            "WinUI bounds UTF-16 units, not characters, so the host cuts what is typed; typing proves it",
        "read maximumLength of TextEditor":
            "WinUI bounds UTF-16 units, not characters, so the host cuts what is typed; typing proves it",
        "read maximumLength of SearchField":
            "WinUI bounds UTF-16 units, not characters, so the host cuts what is typed; typing proves it",
        "read contentPadding of Grid": "WinUI's panel places its children where SwiftOmniUI's layout says; their frames prove it",
        "read contentPadding of HStack": "WinUI's panel places its children where SwiftOmniUI's layout says; their frames prove it",
        "read contentPadding of VStack": "WinUI's panel places its children where SwiftOmniUI's layout says; their frames prove it",
        "read contentPadding of ZStack": "WinUI's panel places its children where SwiftOmniUI's layout says; their frames prove it",
        "read contentPadding of ScrollView": "WinUI's panel places its children where SwiftOmniUI's layout says; their frames prove it",
        "read spacing of HStack": "WinUI's panel places its children where SwiftOmniUI's layout says; their frames prove it",
        "read spacing of VStack": "WinUI's panel places its children where SwiftOmniUI's layout says; their frames prove it",
    ]

    /// The host the driver started last.
    var renderer: WinUIRenderer?

    /// What the host wrote to its log since the driver started it.
    let written = WinUILogLines()

    var register: HostRegister { WinUIRealization.register }

    func start(clock: TestClock?, reducesMotion: Bool, _ page: @escaping @Sendable @MainActor () -> any Page) -> MountedTree {
        written.listen()
        Self.emptyStore()
        let renderer = WinUIRenderer.running(clock: clock, reducesMotion: reducesMotion, page)
        self.renderer = renderer
        return renderer.runtime.tree
    }

    func forgetWhatIsKept() {
        Self.emptyStore()
    }

    func step() {
        renderer?.step()
    }

    func turn() {
        renderer?.runtime.pump.turn()
    }

    func frame() {
        renderer?.frame()
    }

    func withFixtureWindowPhases(for windows: [MountedElement], _ check: () throws -> Void) throws {
        guard let renderer, renderer === WinUIRenderer.shared else {
            throw DriverCannot("scope activation inputs to the fixture's active WinUI runtime")
        }
        let native = try windows.map { try window(of: $0) }
        let numbers = Set(native.map(\.number))
        let handles = native.map(\.handle)
        guard numbers.count == windows.count else { throw DriverCannot("find distinct owned fixture windows") }
        let previous = WinUITestHost.fixtureWindowPhases
        WinUITestHost.fixtureWindowPhases = (ObjectIdentifier(renderer), numbers)
        defer { WinUITestHost.fixtureWindowPhases = previous }
        try check()
        guard try windows.map({ try window(of: $0).handle }) == handles else {
            throw DriverCannot("keep the same native windows across the fixture's phases")
        }
    }

    func perform(_ act: UserAct, on element: MountedElement) throws {
        let view = (element.native as? WinUIElement)?.view
        switch (act, view) {
        case (.activate, _) where element.parent?.type == .list:
            guard let items = (element.parent?.native as? WinUIElement)?.view as? WinUIItemsView,
                  case .manual(let identity) = element.id, items.activateForTesting(identity)
            else { throw DriverCannot(act, on: element) }
        case (.choose(let place), let items as WinUIItemsView): items.chooseForTesting(place)
        case (.scroll(let target), let items as WinUIItemsView): items.scrollForTesting(to: target)
        case (.activate, _): try activate(element, view)
        case (.toggle, let toggle as WinUIToggleView): toggle.toggle()
        case (.toggle, _) where element.type == .navigationSplitView: try window().titleBar.chose(-2)
        case (.slide(let value), let slider as WinUISliderView): slider.move(to: value)
        case (.step(let up), let stepper as WinUIStepperView): swiftomniui_winui_stepper_step_as_user(stepper.handle, up)
        case (.enterWords(let words), let stepper as WinUIStepperView):
            swiftomniui_winui_stepper_enter_as_user(stepper.handle, words)
        case (.type(let words), let search as WinUISearchFieldView):
            // A search box tells the words a moment after it takes them, as a key is told before the next is typed.
            guard takesTyping(search) else { break }
            search.type(words)
            for _ in 0..<150 where element.value(.text)?.string != words { step() }
        case (.type(let words), let field as WinUIInputView): type(words, into: field)
        case (.submit, let search as WinUISearchFieldView): swiftomniui_winui_search_submit_as_user(search.handle)
        case (.choose(let place), let picker as WinUIPickerView):
            swiftomniui_winui_picker_choose_as_user(picker.handle, Int32(place))
        case (.choose(let place), _) where element.type == .tabView: try chooseTab(place, of: element)
        case (.open, let picker as WinUIPickerView): swiftomniui_winui_picker_open_as_user(picker.handle, true)
        case (.close, let picker as WinUIPickerView): swiftomniui_winui_picker_open_as_user(picker.handle, false)
        case (.open, let picker as WinUIDatePickerView): swiftomniui_winui_date_set_open(picker.handle, true)
        case (.close, let picker as WinUIDatePickerView): swiftomniui_winui_date_set_open(picker.handle, false)
        case (.close, let popover as WinUIPopoverView): popover.dismissAsUser()
        case (.pickDate(let day), let picker as WinUIDatePickerView):
            swiftomniui_winui_date_pick_as_user(picker.handle, Int32(day.year), Int32(day.month), Int32(day.day))
        case (.pickTime(let time), let picker as WinUITimePickerView):
            swiftomniui_winui_time_pick_as_user(picker.handle, Int32(time.hour), Int32(time.minute))
        case (.pressDown(let point), let view?): try press(view, down: true, at: point, element)
        case (.lift(let point), let view?): try press(view, down: false, at: point, element)
        case (.drag(let point), let canvas as WinUICanvasView): canvas.pressed(phase: 1, at: point)
        case (.drag(let point), let view?) where view.hearing.contains(.pointer):
            view.heard(.pointer(.pointerMoved, point))
        case (.hover(let point), let view?) where view.hearing.contains(.pointer):
            view.heard(.pointer(.pointerEntered, point))
            view.heard(.pointer(.pointerMoved, point))
        case (.leave, let view?) where view.hearing.contains(.pointer):
            view.heard(.pointer(.pointerExited, Point(x: 0, y: 0)))
        case (.tap(let count), let view?) where view.hearing.contains(.taps):
            for run in 1...max(count, 1) { view.heard(.tap(run: run)) }
        case (.pan(let offset), let view?) where view.hearing.contains(.drags):
            // The press the relay tells, which the host layer's rule makes a drag.
            view.heardPress(phase: 0, at: Point(x: 100, y: 100))
            view.heardPress(phase: 1, at: Point(x: 100 + offset.x, y: 100 + offset.y))
            view.heardPress(phase: 2, at: Point(x: 100 + offset.x, y: 100 + offset.y))
        case (.pinch(let scale, let point), let view?) where view.hearing.contains(.pinches):
            view.heard(.pinch(.started, scale: 1, at: point))
            view.heard(.pinch(.running, scale: scale, at: point))
            view.heard(.pinch(.completed, scale: 1, at: point))
        case (.scroll(let offset), let scroll as WinUIScrollView): scroll.scroller.move(to: offset)
        case (.dropFiles(let paths), _):
            // The system's files let go on the element, at its middle: what an Explorer drop raises.
            guard let target = element.native as? WinUIElement else { throw DriverCannot(act, on: element) }
            let place = try place(of: element)
            target.send(.dropPaths, [.strings(paths), .numbers([place.width / 2, place.height / 2])])
        case (.openLink(let link), _):
            // The shell handing the application a link - a document activated, a protocol taken.
            guard let runtime = renderer?.runtime else { throw DriverCannot(act, on: element) }
            runtime.core.raise(AppContract.urlOpened, link)
        case (.focus, let view?): _ = swiftomniui_winui_focus(view.handle, true)
        case (.goBack, _) where element.type == .navigationStack: try window().titleBar.chose(-1)
        case (.goBack, _) where element.type == .windowScene: try window().titleBar.chose(-3)
        case (.close, _) where element.type == .windowScene: swiftomniui_winui_window_close(try window(of: element).handle)
        case (.minimize, _) where element.type == .windowScene: try state(of: element, minimized: true, activated: false)
        case (.restore, _) where element.type == .windowScene: try state(of: element, minimized: false, activated: true)
        case (.switchAway, _) where element.type == .windowScene:
            for window in renderer?.windows ?? [] {
                WinUICallbacks.table.windowStateChanged(window.window.number, false, false)
            }
        case (.switchBack, _) where element.type == .windowScene: try state(of: element, minimized: false, activated: true)
        case (.bringToFront, _) where element.type == .windowScene:
            let front = try window(of: element)
            for window in renderer?.windows ?? [] where window.window !== front {
                WinUICallbacks.table.windowStateChanged(window.window.number, false, false)
            }
            try state(of: element, minimized: false, activated: true)
        case (.answer(let caption, let words), _): try answer(caption, typing: words)
        default: throw DriverCannot(act, on: element)
        }
    }

    /// Where the element's view stands in its window's content, as WinUI laid it out - an item in its cell included.
    func place(of element: MountedElement) throws -> Rect {
        guard let view = (element.native as? WinUIElement)?.view else {
            throw DriverCannot("read where \(element.type.name) stands")
        }
        let (corner, size) = (view.origin, view.laidOutFrame)
        return Rect(x: corner.x, y: corner.y, width: size.width, height: size.height)
    }

    /// The window the host shows its page in.
    func window() throws -> WinUIWindow {
        guard let window = renderer?.window else { throw DriverCannot("find the window") }
        return window
    }

    /// The window `element` stands in.
    func window(of element: MountedElement) throws -> WinUIWindow {
        guard let window = renderer?.controller(of: element)?.window else { throw DriverCannot("find the window") }
        return window
    }

    /// Tells the state of the window `element` stands in as its own events do.
    private func state(of element: MountedElement, minimized: Bool, activated: Bool) throws {
        WinUICallbacks.table.windowStateChanged(try window(of: element).number, minimized, activated)
    }

    /// A click on a button, a menu's item chosen, a toolbar's action chosen, a view that hears taps pressed as
    /// assistive technology presses it.
    private func activate(_ element: MountedElement, _ view: WinUIView?) throws {
        switch view {
        case let button as WinUIButtonView:
            swiftomniui_winui_button_invoke(button.handle)
            return
        case let view? where view.hearing.contains(.taps):
            guard swiftomniui_winui_press(view.handle) else { throw DriverCannot(.activate, on: element) }
            return
        default: break
        }
        if element.type == .menuItem, let (owner, index) = menuPlace(of: element) {
            swiftomniui_winui_menus_choose(owner.handle, Int32(index))
            return
        }
        if element.type == .toolbarItem, let index = try actionPlace(of: element) {
            try window().titleBar.chose(index)
            return
        }
        throw DriverCannot(.activate, on: element)
    }

    /// A pointer pressed down or let go: a button held, a canvas pressed, a slider's thumb taken, and a view that hears
    /// the pointer told.
    private func press(_ view: WinUIView, down: Bool, at point: Point, _ element: MountedElement) throws {
        var done = false
        if view.hearing.contains(.pointer) {
            view.heard(.pointer(down ? .pointerPressed : .pointerReleased, point))
            done = true
        }
        switch view {
        case let button as WinUIButtonView:
            WinUICallbacks.table.held(button.number, down)
            done = true
        case let canvas as WinUICanvasView:
            canvas.pressed(phase: down ? 0 : 2, at: point)
            done = true
        case let slider as WinUISliderView:
            WinUICallbacks.table.held(slider.number, down)
            done = true
        default: break
        }
        if !done { throw DriverCannot(down ? .pressDown(at: point) : .lift(at: point), on: element) }
    }

    /// Chooses the tab at `place` of a tabbed view: in the window's row where the window shows its tabs, else in the row
    /// the view shows.
    private func chooseTab(_ place: Int, of element: MountedElement) throws {
        guard let tabs = (element.native as? WinUIElement)?.view as? WinUITabbedView else {
            throw DriverCannot(.choose(place), on: element)
        }
        let row: WinUIView = tabs.tabsShownByWindow ? try window().tabRow : tabs.row
        swiftomniui_winui_tabs_choose_as_user(row.handle, Int32(place))
    }

    /// Answers the question showing as the user does, by its button of `caption`, its field first holding `words`:
    /// a dialog takes a press once WinUI has shown it whole, so the press is tried until it lands.
    private func answer(_ caption: String, typing words: String?) throws {
        guard let content = try window().content else { throw DriverCannot("answer a question with no window") }
        for _ in 0..<150 {
            if let asked = asked(over: content.handle), let button = Self.button(of: caption, in: asked),
               swiftomniui_winui_answer(content.handle, button, words) {
                WinUITestHost.pump(0.05)
                return
            }
            step()
        }
        throw DriverCannot("answer by \(caption)")
    }

    /// The place of the dialog's button of `caption`: its accept 0, its cancel 1, its choices from 2; nil for none.
    private static func button(of caption: String, in asked: WinUIAsked) -> Int32? {
        if caption == asked.accept { return 0 }
        if caption == asked.cancel { return 1 }
        return asked.choices.firstIndex(of: caption).map { Int32($0 + 2) }
    }

    /// Types `words` as the whole of a field's words: written outside a program's write, which WinUI reports through
    /// the keyboard's `TextChanging`; a box WinUI holds read only takes none, as its keyboard takes none.
    /// Design: docs/design/platforms/winui/conformance.md#typing
    private func type(_ words: String, into field: WinUIInputView) {
        guard takesTyping(field) else { return }
        swiftomniui_winui_field_set_text(field.handle, words)
        // The real TextChanged, including the host's grapheme bound, arrives
        // through the native message pump before the next user act.
        step()
    }

    /// Whether the keyboard reaches `field`: none reaches a text box WinUI holds read only.
    private func takesTyping(_ field: WinUIInputView) -> Bool {
        var facts = [Int32](repeating: 0, count: 9)
        swiftomniui_winui_field_facts(field.handle, &facts)
        return facts[0] == 0
    }

    /// The folder the host keeps the application's values in while a test drives it, its own and empty at each start.
    private static let store: String = {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftomniui-conformance-\(ProcessInfo.processInfo.processIdentifier)").path
        swiftomniui_winui_set_store(folder)
        return folder
    }()

    private static func emptyStore() {
        for file in [WinUIPersistence.valuesFile, WinUIPersistence.scenesFile] {
            try? FileManager.default.removeItem(atPath: store + "\\" + file)
        }
    }
}
