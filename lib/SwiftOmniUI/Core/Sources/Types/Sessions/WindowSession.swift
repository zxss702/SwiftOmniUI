//
//  WindowSession.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/11/13.
//

/// A window as it runs: its lifecycle, title, requested geometry, chrome,
/// presented pages, and close operation.
///
///     @Environment private var window: WindowSession
///
///     VStack { … }
///         .onAppear {
///             window.title = "Gallery"
///             window.width = 1100
///             window.height = 800
///         }
///         .onChange(of: window.phase) {
///             if window.phase == .stopped { try await save() }
///         }
///
///     Button("Close").onClicked { try await window.close() }
///
/// Every window offers its own, so a view acts on the window it is in, and
/// what the window is told stands until it is told otherwise. See
/// `ApplicationSession` for what a session is.
///
/// Geometry is a request to a host that exposes movable or resizable windows.
/// Each axis is independent: changing width does not restore an old height,
/// and changing x does not restore an old y. A `nil` axis stays under native
/// window management, including platform restoration and the user's resizing.
/// Full-screen hosts may retain these values without presenting geometry.
public final class WindowSession {
    /// Where the window stands in its life right now. Starts `.created`.
    @State public internal(set) var phase: WindowPhase = .created

    /// What the window is called in native window chrome and system surfaces.
    @State public var title: String? = nil

    /// The horizontal position of the outer frame's top-left corner in the
    /// host's desktop coordinate space, where the platform lets an
    /// application place its windows.
    @State public var x: Double? = nil

    /// The vertical position of the outer frame's top-left corner in the
    /// host's desktop coordinate space, where the platform lets an
    /// application place its windows.
    @State public var y: Double? = nil

    /// The requested width of the window's content area.
    ///
    /// A size, not a fixed one: the user can still resize the window within
    /// whatever minimum and maximum it was given. For a size that cannot be
    /// changed, say so - a maximum equal to the minimum.
    @State public var width: Double? = nil

    /// The requested height of the window's content area.
    @State public var height: Double? = nil

    /// The minimum width of the window's content area.
    @State public var minimumWidth: Double? = nil

    /// The minimum height of the window's content area.
    @State public var minimumHeight: Double? = nil

    /// The maximum width of the window's content area.
    /// A smaller value than `minimumWidth` is treated as `minimumWidth`.
    @State public var maximumWidth: Double? = nil

    /// The maximum height of the window's content area.
    /// A smaller value than `minimumHeight` is treated as `minimumHeight`.
    @State public var maximumHeight: Double? = nil

    /// The rectangle of the whole desktop the window is to cover, in device
    /// pixels, counted from the desktop's own corner - the way a platform
    /// counts it, not the way the four requests above do.
    ///
    ///     window.screenFrame = Rect(display.x, display.y, display.width, display.height)
    ///
    /// Those count a place from the work area of the screen the window stands
    /// on, so they leave the system's bars uncovered and reach no other
    /// screen, and they count in DIPs, which over a desktop of screens that
    /// differ are no one screen's. A window that covers a screen exactly -
    /// one that stands over what the user works at - asks this way, and is
    /// then the size it is placed at, having no frame of its own to add.
    /// `nil` leaves the window under those four.
    @State public var screenFrame: Rect? = nil

    /// Whether the user may maximize the window through the platform's own
    /// ways of doing so, where the platform lets an application say.
    @State public var isMaximizable: Bool? = nil

    /// Whether the user may minimize the window through the platform's own
    /// ways of doing so, where the platform lets an application say.
    @State public var isMinimizable: Bool? = nil

    /// Whether the desktop shows through the window, blurred - under whatever
    /// its pages leave uncovered or paint in a colour that lets it through,
    /// such as a background with an alpha or the margin around a floating
    /// sidebar.
    ///
    ///     window.isTranslucent = true
    ///
    /// A desktop host lays its windows' own material under the pages; a host
    /// whose windows cannot show what is behind them keeps them opaque, and
    /// the application's colours read as they are written. `nil` keeps the
    /// platform's opaque window.
    @State public var isTranslucent: Bool? = nil

    /// Authored window chrome presented by hosts that support a custom title
    /// area.
    ///
    ///     .onAppear {
    ///         if device.formFactor == .desktop {
    ///             window.titleBar = TitleBar("Notes").trailingContent { AccountButton() }
    ///         }
    ///     }
    ///
    /// A view in one of the bar's slots is built where the bar is shown, and
    /// follows its own state.
    @State public var titleBar: TitleBar? = nil

    /// The pages presented over the window, with the last page on top.
    ///
    ///     @State private var sheets: [Sheet] = []
    ///
    ///     .onAppear {
    ///         window.modalStack = ModalStack($sheets) { sheet in
    ///             switch sheet {
    ///             case .settings: SettingsPage(sheets: $sheets)
    ///             case .about: AboutPage()
    ///             }
    ///         }
    ///     }
    ///
    /// Written once: the stack reads the array as the window is built, so
    /// presenting a page is `sheets.append(.settings)`, dismissing one is a
    /// `remove`, and a sheet the user drags away truncates the array itself.
    /// It belongs to the window rather than to any individual page. See
    /// `ModalStack`.
    @State public var modalStack: ModalStack? = nil

    /// The views laid over the window's page and every page presented over
    /// it - a notice that stays while the pages change under it - each under
    /// a key of the application's.
    ///
    ///     extension OverlayKey {
    ///         static let offline = OverlayKey("offline")
    ///     }
    ///
    ///     .onChange(of: connection.isOnline) {
    ///         window.overlays[.offline] = connection.isOnline ? nil : OfflineBanner()
    ///     }
    ///
    /// Each has the page's whole area and stands where its alignments put it;
    /// a click beside it goes on to what is under it, and a layout of its own
    /// that fills the area passes a click on with `.letsInputThrough(true)`.
    /// See `WindowOverlays`.
    @State public var overlays = WindowOverlays()

    /// The key the tree knows the window by in its scene.
    let key: String

    /// The scene the window is in - nothing for the one a view outside every
    /// window reads, and nothing once that scene has ended.
    weak var record: SceneRecord?

    /// A window's own, made by the scene it is in.
    init(key: String, record: SceneRecord?) {
        self.key = key
        self.record = record
    }

    /// A fresh instance, for providing a fake to one branch with
    /// `.environment(...)` - one that closes nothing.
    public convenience init() {
        self.init(key: "", record: nil)
    }

    /// Closes the window. A named Window closes independently; an unnamed
    /// main window closes its scene with every window of it.
    ///
    /// - Throws: `WindowError.noScene` for a window of no open scene - one
    ///   whose scene has ended included, whoever still holds it -
    ///   `WindowError.notOpen` for one already closed, and
    ///   `WindowError.unsupported` where the host cannot close this window
    ///   independently.
    public nonisolated(nonsending) func close() async throws {
        guard let record, Scenes.shared.record(id: record.id) === record else {
            throw WindowError.noScene
        }

        if key == SceneElement.mainKey, record.mainWindowType == nil {
            try Scenes.shared.close(record)
        } else {
            try record.closeWindow(key: key)
        }
    }

    var dismissal: DismissAction {
        DismissAction { [record, key] in
            guard let record else { return }
            do {
                if key == SceneElement.mainKey, record.mainWindowType == nil {
                    try Scenes.shared.close(record)
                } else {
                    try record.closeWindow(key: key)
                }
            } catch { reportFailure("Could not dismiss window: \(error).") }
        }
    }

    /// The explicitly authored window properties. An absent value leaves that
    /// capability under native window management.
    var props: [Prop: PropValue] {
        var props: [Prop: PropValue] = [:]

        props.describe(WindowSceneContract.title, title)
        props.describe(WindowSceneContract.x, x)
        props.describe(WindowSceneContract.y, y)
        props.describe(WindowSceneContract.width, width)
        props.describe(WindowSceneContract.height, height)
        props.describe(WindowSceneContract.isMaximizable, isMaximizable)
        props.describe(WindowSceneContract.isMinimizable, isMinimizable)
        props.describe(WindowSceneContract.isTranslucent, isTranslucent)
        props.describe(WindowSceneContract.minimumWidth, minimumWidth)
        props.describe(WindowSceneContract.minimumHeight, minimumHeight)
        props.describe(WindowSceneContract.maximumWidth, maximumWidth)
        props.describe(WindowSceneContract.maximumHeight, maximumHeight)
        props.describe(WindowSceneContract.screenFrame, screenFrame)

        return props
    }

    /// What hangs off the window between its page and its overlay: the chrome
    /// and the modal stack, each as the node the host knows it by - built as
    /// the window is, so the modal stack reads its array there.
    @MainActor var slots: [Node] {
        var slots: [Node] = []

        if let bar = titleBar { slots.append(bar.node) }
        if let stack = modalStack { slots.append(stack.node) }

        return slots
    }
}
