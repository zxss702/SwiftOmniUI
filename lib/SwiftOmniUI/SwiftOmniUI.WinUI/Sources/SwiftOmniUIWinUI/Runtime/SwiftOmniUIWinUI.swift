//
//  SwiftOmniUIWinUI.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// Runs a SwiftOmniUI application as native WinUI 3 controls in the application's own process.
///
/// An application's WinUI head names the application to the host and hands it
/// the thread:
///
///     import HelloWorldUI
///     import SwiftOmniUIWinUI
///
///     SwiftOmniUIWinUI.run(applicationID: "com.swiftomniui.helloworld") {
///         swiftomniui_app_register()
///     }
///
/// `.scripts/WinUI/run-app.ps1` builds the head and lays the Windows App SDK
/// beside it. A control this host does not present yet shows its name in red
/// where it belongs.
public enum SwiftOmniUIWinUI {
    nonisolated(unsafe) private static var initialization: (@MainActor @Sendable () -> Void)?
    nonisolated(unsafe) fileprivate static var activationTrace: (@Sendable (String) -> Void)?

    /// Runs after the native entry has selected this process as the primary instance.
    @MainActor static func initializeApplication() {
        let initialize = initialization
        initialization = nil
        initialize?()
    }

    static func traceActivation(_ line: String) {
        activationTrace?(line)
    }

    /// Keeps this process's windows out of screen capture while the application captures the desktop.
    /// Begin before starting capture and balance every successful begin (zero) with an end after capture stops.
    @MainActor
    public static func beginExcludingAppWindowsFromCapture() -> Int32 {
        swiftomniui_winui_begin_excluding_app_windows_from_capture()
    }

    @MainActor
    public static func endExcludingAppWindowsFromCapture() {
        swiftomniui_winui_end_excluding_app_windows_from_capture()
    }

    /// Starts WinUI on this thread and runs the application until its last window closes.
    ///
    /// - Parameters:
    ///   - applicationID: the single-instance key; nil uses the executable's full path.
    ///     A repeated plain launch activates or reopens the first declared main window.
    ///   - initialize: registers the application and its controls on the UI thread, once in the primary process.
    ///     A secondary process forwards its activation and returns without invoking this closure.
    /// - Returns: the process's exit code - 0, or the failure WinUI started with.
    @discardableResult
    public static func run(
        applicationID: String? = nil, activationTrace: (@Sendable (String) -> Void)? = nil,
        initializing initialize: @escaping @MainActor @Sendable () -> Void = {}
    ) -> Int32 {
        initialization = initialize
        Self.activationTrace = activationTrace
        defer {
            initialization = nil
            Self.activationTrace = nil
        }
        PicturePixels.read = { name in
            let files = PictureArithmetic.files(for: name)
            var size = [Int32](repeating: 0, count: 2)
            var answered = WinUIStrings.withCStrings(files) { names in
                swiftomniui_winui_picture_pixels(names, Int32(files.count), &size, nil, 0)
            }
            guard answered, size[0] > 0, size[1] > 0 else { return nil }
            var rgba = [UInt8](repeating: 0, count: Int(size[0]) * Int(size[1]) * 4)
            answered = rgba.withUnsafeMutableBufferPointer { buffer in
                WinUIStrings.withCStrings(files) { names in
                    swiftomniui_winui_picture_pixels(
                        names, Int32(files.count), &size, buffer.baseAddress, Int64(buffer.count))
                }
            }
            return answered ? PicturePixels(width: Int(size[0]), height: Int(size[1]), rgba: rgba) : nil
        }
        BitmapImage.decode = { bytes in MainActor.assumeIsolated { WinUIImageCodec.decode(bytes) } }
        BitmapImage.encodePNG = { pixels in MainActor.assumeIsolated { WinUIImageCodec.encode(pixels) } }
        BitmapImage.rasterize = { size, scale, drawing in MainActor.assumeIsolated { WinUICanvasView.bitmap(size: size, scale: scale, drawing: drawing) } }
        FontFace.open = { path in WinUIFontFaces.open(path) }
        CanvasTextMeasurement.read = { text, descriptor, room in WinUISystemFontMetrics.measure(text, descriptor: descriptor, room: room) }
        FontMetrics.read = { descriptor in WinUISystemFontMetrics.read(descriptor) }
        Fonts.add = { path in swiftomniui_winui_register_font(path) > 0 }
        for path in Fonts.pending { _ = Fonts.add?(path) }
        Fonts.pending.removeAll()
        var callbacks = WinUICallbacks.table
        if let applicationID {
            return applicationID.withCString { swiftomniui_winui_run_single_instance(&callbacks, $0) }
        }
        return swiftomniui_winui_run_single_instance(&callbacks, nil)
    }
}

/// What the relay calls on the UI thread, each forwarded to the host by the view's number.
/// Design: docs/design/platforms/winui/relay.md#the-callbacks
enum WinUICallbacks {
    static var table: SwiftOmniUIWinUICallbacks {
        SwiftOmniUIWinUICallbacks(
            launched: { WinUIRenderer.launch() },
            turn: { MainActor.assumeIsolated { WinUIDoorbell.turn() } },
            frame: { time in MainActor.assumeIsolated { WinUIFrameClock.current?.frame(renderingTime: time) } },
            measure: { view, width, height, size in
                // The relay's own out-parameter, written on the thread that handed it over.
                nonisolated(unsafe) let size = size
                MainActor.assumeIsolated {
                    guard let measuredView = WinUIView.find(view), let size else { return }
                    let measured: LayoutSize
                    // Keep the enclosing Arrange visible to structural safety
                    // checks. The measured child has its own phase scope.
                    if let layout = measuredView as? WinUILayoutView {
                        measured = layout.measure(width: width, height: height)
                    } else if let image = measuredView as? WinUIImageView {
                        measured = image.measureAsNativeContent(width: width, height: height)
                    } else {
                        return
                    }
                    size[0] = measured.width
                    size[1] = measured.height
                }
            },
            arrange: { view, width, height in
                MainActor.assumeIsolated {
                    if WinUIWindow.arrangeRootHost(number: view, width: width, height: height) {
                        WinUIRenderer.shared?.runtime.frames.laidOut()
                        return
                    }
                    if let layout = WinUIView.find(view) as? WinUILayoutView {
                        if !WinUILayoutEngine.shared.consumeArrangedInCurrentPass(layout.number, width: width, height: height) {
                            layout.arrange(width: width, height: height)
                        }
                    } else {
                        WinUIView.find(view)?.commitNativeAllocation(width: width, height: height)
                    }
                    WinUIRenderer.shared?.runtime.frames.laidOut()
                }
            },
            layoutCommitted: {
                MainActor.assumeIsolated { WinUIRenderer.shared?.commitSettledLayout() }
            },
            viewportChanged: { view, x, y, width, height, _, _ in
                MainActor.assumeIsolated {
                    (WinUIView.find(view) as? WinUILazyView)?.viewportReported(
                        Rect(x: x, y: y, width: width, height: height))
                }
            },
            clicked: { view in
                MainActor.assumeIsolated { WinUIView.find(view)?.clicked() }
            },
            toggled: { view, on in
                MainActor.assumeIsolated { WinUIView.find(view)?.toggled(on) }
            },
            valueChanged: { view, value in
                MainActor.assumeIsolated { (WinUIView.find(view) as? WinUIValueView)?.onValueChanged?(value) }
            },
            textChanged: { view, utf8 in
                let text = utf8.map { String(cString: $0) } ?? ""
                MainActor.assumeIsolated { (WinUIView.find(view) as? WinUIInputView)?.typed(text) }
            },
            selectionChanged: { view, start, length in
                MainActor.assumeIsolated {
                    (WinUIView.find(view) as? WinUIInputView)?.selectionChanged(utf16Start: Int(start), utf16Length: Int(length))
                }
            },
            transformPaste: { view, utf8, destination in
                guard let utf8, let text = String(validatingCString: utf8) else { return }
                nonisolated(unsafe) let destination = destination
                MainActor.assumeIsolated {
                    guard let destination, let editor = WinUIView.find(view) as? WinUITextEditorView,
                          let replacement = editor.pasteTextTransform?(text) else { return }
                    replacement.withCString {
                        swiftomniui_winui_editor_set_paste_replacement(destination, $0, replacement.utf8.count)
                    }
                }
            },
            submitted: { view in
                MainActor.assumeIsolated { (WinUIView.find(view) as? WinUIInputView)?.onSubmitted?() }
            },
            scrolling: { view, x, y, fx, fy in
                MainActor.assumeIsolated {
                    WinUILayoutEngine.shared.invalidateWindowOrigins()
                    guard let scroller = WinUIView.find(view) as? WinUIScrollerView else { return }
                    scroller.nextOffset = Point(x: x, y: y)
                    scroller.finalOffset = Point(x: fx, y: fy)
                    // Queue viewport work as soon as ViewChanged reports it.
                    // Ears only record/coalesce here; realization runs after
                    // this native callback, before waiting another display frame.
                    scroller.onScrolled?(Point(x: x, y: y))
                    scroller.ears.removeAll { $0.owner == nil }
                    for ear in scroller.ears { ear.moved() }
                    WinUIRenderer.shared?.runtime.frames.scrolled()
                }
            },
            scrollPreparing: { view, x, y, correlation in
                MainActor.assumeIsolated {
                    guard let scroller = WinUIView.find(view) as? WinUIScrollerView else { return }
                    scroller.ears.removeAll { $0.owner == nil }
                    scroller.prepareControllerJump(to: Point(x: x, y: y), correlation: correlation)
                }
            },
            scrolled: { view, x, y in
                MainActor.assumeIsolated {
                    WinUILayoutEngine.shared.invalidateWindowOrigins()
                    guard let scroller = WinUIView.find(view) as? WinUIScrollerView else { return }
                    scroller.nextOffset = nil
                    scroller.finalOffset = nil
                    scroller.ears.removeAll { $0.owner == nil }
                    for ear in scroller.ears { ear.moved() }
                    scroller.onScrolled?(Point(x: x, y: y))
                    WinUIRenderer.shared?.runtime.frames.scrolled()
                }
            },
            held: { view, holding in
                MainActor.assumeIsolated {
                    WinUIView.find(view)?.held(holding)
                }
            },
            chosen: { view, index in
                MainActor.assumeIsolated { WinUIView.find(view)?.chose(Int(index)) }
            },
            presented: { view, open in
                MainActor.assumeIsolated { WinUIView.find(view)?.presented(open) }
            },
            environmentChanged: {
                MainActor.assumeIsolated { WinUIRenderer.shared?.environmentChanged() }
            },
            heard: { view, what, phase, x, y, scale in
                if what == SwiftOmniUIHeardPress {
                    return MainActor.assumeIsolated { WinUIView.find(view)?.heardPress(phase: phase, at: Point(x: x, y: y)) }
                }
                if what == SwiftOmniUIHeardTap {
                    return MainActor.assumeIsolated { WinUIView.find(view)?.heardTap(run: Int(phase), at: Point(x: x, y: y)) }
                }
                if what == SwiftOmniUIHeardContextRequested {
                    return MainActor.assumeIsolated { WinUIView.find(view)?.heardContextRequested(at: Point(x: x, y: y)) }
                }
                if phase == 1 && what == SwiftOmniUIHeardPointerMoved {
                    return MainActor.assumeIsolated { WinUIPassiveHover.pointerMoved(to: Point(x: x, y: y), inWindow: view) }
                }
                if phase == 1 && what == SwiftOmniUIHeardPointerExited {
                    return MainActor.assumeIsolated { WinUIPassiveHover.pointerExited(window: view) }
                }
                guard let heard = HeardInput(what, phase: phase, x: x, y: y, scale: scale) else { return }
                MainActor.assumeIsolated { WinUIView.find(view)?.heard(heard) }
            },
            answered: { ticket, accepted, utf8 in
                let words = utf8.map { String(cString: $0) }
                MainActor.assumeIsolated { WinUIRenderer.shared?.answered(ticket: ticket, accepted: accepted, words: words) }
            },
            filesChosen: { ticket, count, paths, names, failure in
                let files = (0..<Int(count)).compactMap { index -> ChosenFile? in
                    guard let path = paths?[index], let name = names?[index] else { return nil }
                    return ChosenFile(address: String(cString: path), name: String(cString: name))
                }
                let why = failure.map { String(cString: $0) }
                MainActor.assumeIsolated { WinUIRenderer.shared?.fileToolkit.chose(ticket: ticket, files: files, failure: why) }
            },
            fileRead: { ticket, bytes, length, failure in
                let read = bytes.map { Array(UnsafeBufferPointer(start: $0, count: Int(length))) } ?? []
                let why = failure.map { String(cString: $0) }
                MainActor.assumeIsolated { WinUIRenderer.shared?.fileToolkit.read(ticket: ticket, bytes: read, failure: why) }
            },
            launchAnswered: { ticket, taken in
                MainActor.assumeIsolated { WinUIRenderer.shared?.fileToolkit.launched(ticket: ticket, taken: taken) }
            },
            canvasPressed: { view, phase, x, y in
                MainActor.assumeIsolated {
                    (WinUIView.find(view) as? WinUICanvasView)?.pressed(phase: phase, at: Point(x: x, y: y))
                }
            },
            picked: { view, first, second, third in
                MainActor.assumeIsolated { WinUIView.find(view)?.picked(first, second, third) }
            },
            menuChosen: { view, index in
                MainActor.assumeIsolated { WinUIView.find(view)?.menuChosen(Int(index)) }
            },
            focused: { view, focused in
                MainActor.assumeIsolated { WinUIView.find(view)?.focusChanged(focused) }
            },
            windowStateChanged: { window, minimized, activated in
                MainActor.assumeIsolated {
                    WinUIRenderer.shared?.windowStateChanged(number: window, minimized: minimized, activated: activated)
                }
            },
            windowClosed: { window in
                MainActor.assumeIsolated { WinUIRenderer.shared?.windowClosed(number: window) }
            },
            itemCell: { _, _, _ in nil },
            itemHeld: { _, _, _ in },
            itemLetGo: { _, _ in },
            itemsChose: { _, _ in },
            itemInvoked: { _, _ in },
            itemsShowing: { _, _, _ in },
            urlOpened: { utf8 in
                guard let url = utf8.map({ String(cString: $0) }) else { return }
                MainActor.assumeIsolated { WinUIRenderer.shared?.urlOpened(url) }
            },
            activated: {
                MainActor.assumeIsolated { WinUIRenderer.shared?.activateInitialWindow() }
            },
            menuContentRequested: { view, mount in
                MainActor.assumeIsolated {
                    guard let host = WinUIRenderer.shared,
                          let source = WinUIView.find(view)?.sourceElement ?? host.runtime.tree.root else { return }
                    source.requestMenuContent(mount: mount == 0 ? nil : mount, in: host.runtime)
                }
            },
            paneWidthChanged: { view in
                MainActor.assumeIsolated { (WinUIView.find(view) as? WinUISidebarView)?.paneWidthChanged() }
            },
            isProgramWriting: { MainActor.assumeIsolated { ProgramWrite.isWriting } },
            windowShortcut: { window, command in
                MainActor.assumeIsolated {
                    WinUIRenderer.shared?.handleStandardShortcut(window: window, command: command) ?? false
                }
            },
            activationTrace: { line in
                guard let line else { return }
                SwiftOmniUIWinUI.activationTrace?(String(cString: line))
            })
    }
}
