//
//  WindowTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/11/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `WindowSceneContract` on a host: a window hears each phase of its life - made and brought to the front, put behind
/// another application and back, put away and brought back, closed - and a modal the user takes away; it stands with
/// the title, the size, the place, the bounds and the chrome its session asks for, and a window a scene opens is of
/// its kind, for its value, floating or hiding as its group says.
@_spi(Host) public enum WindowTests: ConformanceFamily {
    public static let name = "WindowScene"

    public static var cases: [ConformanceCase] {
        [
            Aspects.holds(WindowSceneContract.defaultPosition, on: "WindowScene", .center, then: .topLeading),
            Aspects.holds(WindowSceneContract.resizability, on: "WindowScene", .contentMinSize, then: .contentSize),
            ConformanceCase("aWindowIsMadeAndComesToTheFront", proves: [
                Covered(WindowSceneContract.self), Covered(WindowSceneContract.created), Covered(WindowSceneContract.activated),
            ]) { s in
                let log = Received<WindowPhase>()
                s.start { WindowPhasePage(log: log) }

                s.settle { log.values.last == .activated }
                s.expect(log.values.first, .created, "made first")
                s.expect(log.values.last, .activated, "then in front")
            },
            ConformanceCase("anotherApplicationInFrontPutsItBehindAndBack", proves: [
                Covered(WindowSceneContract.deactivated), Covered(WindowSceneContract.activated),
            ]) { s in
                let log = Received<WindowPhase>()
                s.start { WindowPhasePage(log: log) }
                let window = try s.element(ofType: WindowSceneContract.nodeType)
                s.settle { log.values.last == .activated }

                try s.perform(.switchAway, on: window)
                s.settle { log.values.last == .deactivated }
                s.expect(log.values.last, .deactivated, "behind another application")
                try s.perform(.switchBack, on: window)
                s.settle { log.values.last == .activated }
                s.expect(log.values.last, .activated, "in front again")
            },
            ConformanceCase("aWindowPutAwayStopsAndResumesWhenBroughtBack", proves: [
                Covered(WindowSceneContract.stopped), Covered(WindowSceneContract.resumed),
            ]) { s in
                let log = Received<WindowPhase>()
                s.start { WindowPhasePage(log: log) }
                let window = try s.element(ofType: WindowSceneContract.nodeType)
                s.settle { log.values.last == .activated }

                try s.perform(.minimize, on: window)
                s.settle { log.values.last == .stopped }
                s.expect(log.values.last, .stopped, "put away")
                try s.perform(.restore, on: window)
                s.settle { log.values.contains(.resumed) && log.values.last == .activated }
                s.expect(log.values.suffix(2).map { $0 }, [.resumed, .activated], "brought back on its way to the front")
            },
            ConformanceCase("aClosedWindowHearsItIsGoing", proves: [Covered(WindowSceneContract.destroying)]) { s in
                let log = Received<WindowPhase>()
                s.start { WindowPhasePage(log: log) }
                let window = try s.element(ofType: WindowSceneContract.nodeType)
                s.settle { log.values.last == .activated }

                try s.perform(.close, on: window)
                s.settle { log.values.last == .destroying }
                s.expect(log.values.last, .destroying)
            },
            ConformanceCase("aModalTheUserTakesAwayIsHeardByItsWindow", proves: [
                Covered(WindowSceneContract.modalPopped), Covered(ModalStackContract.self),
            ]) { s in
                let sheets = State(wrappedValue: [1])
                s.start { SheetsPage(sheets: sheets, log: Received()) }
                try s.settle { try s.held(VisualElementContract.isVisible, on: s.element("sheet1")) == true }

                try s.perform(.goBack, on: s.element(ofType: WindowSceneContract.nodeType))
                s.settle { sheets.wrappedValue.isEmpty }
                s.expect(sheets.wrappedValue, [], "the window heard none remain, and the state took it")
            },
            holds(WindowSceneContract.title, "Notes", then: "Drafts") { $0.title = $1 },
            holds(WindowSceneContract.width, 640, then: 800) { $0.width = $1 },
            holds(WindowSceneContract.height, 480, then: 600) { $0.height = $1 },
            holds(WindowSceneContract.x, 40, then: 120) { $0.x = $1 },
            holds(WindowSceneContract.y, 30, then: 90) { $0.y = $1 },
            holds(WindowSceneContract.minimumWidth, 300, then: 400) { $0.minimumWidth = $1 },
            holds(WindowSceneContract.minimumHeight, 200, then: 300) { $0.minimumHeight = $1 },
            holds(WindowSceneContract.maximumWidth, 1200, then: 1000) { $0.maximumWidth = $1 },
            holds(WindowSceneContract.maximumHeight, 900, then: 800) { $0.maximumHeight = $1 },
            holds(WindowSceneContract.isMaximizable, false, then: true) { $0.isMaximizable = $1 },
            holds(WindowSceneContract.isMinimizable, false, then: true) { $0.isMinimizable = $1 },
            holds(WindowSceneContract.isTranslucent, true, then: false) { $0.isTranslucent = $1 },
            holdsOverlay(WindowSceneContract.alwaysOnTop, .alwaysOnTop),
            holdsOverlay(WindowSceneContract.excludesFromCapture, .excludesFromCapture),
            holdsOverlay(WindowSceneContract.ignoresMouseEvents, .ignoresMouseEvents),
            holdsOverlay(WindowSceneContract.isTransparent, .isTransparent),
            holds(WindowSceneContract.screenFrame, Rect(0, 0, 1920, 1080), then: Rect(1920, 0, 2560, 1440)) {
                $0.screenFrame = $1
            },
            ConformanceCase("aWindowAScenesGroupOpensIsOfItsKindForItsValue", proves: [
                Covered(WindowSceneContract.windowType), Covered(WindowSceneContract.windowValue),
            ]) { s in
                try s.start(application: { NotesApplication() })
                try s.perform(.activate, on: s.element("open"))
                s.settle { s.elements(ofType: WindowSceneContract.nodeType).count == 2 }
                guard let note = s.elements(ofType: WindowSceneContract.nodeType).last else { return s.fail("no second window") }

                try s.settle { try s.held(WindowSceneContract.windowValue, on: note) == "7" }
                s.expect(try s.held(WindowSceneContract.windowType, on: note), NotesApplication.note)
                s.expect(try s.held(WindowSceneContract.windowValue, on: note), "7")
            },
            ConformanceCase("aWindowOfTheGroupFloatsWhileTheApplicationIsInFront", proves: [
                Covered(WindowSceneContract.floatsOnTop),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                try s.start(application: { NotesApplication() })
                try s.perform(.activate, on: s.element("open"))
                s.settle { s.elements(ofType: WindowSceneContract.nodeType).count == 2 }
                let windows = s.elements(ofType: WindowSceneContract.nodeType)
                guard let main = windows.first, let note = windows.last else { return s.fail("no second window") }

                try s.perform(.bringToFront, on: note)
                try s.settle { try s.held(WindowSceneContract.floatsOnTop, on: note) == true }
                s.expect(try s.held(WindowSceneContract.floatsOnTop, on: note), true, "over the application's windows")
                try s.perform(.switchAway, on: main)
                try s.settle { try s.held(WindowSceneContract.floatsOnTop, on: note) == false }
                s.expect(try s.held(WindowSceneContract.floatsOnTop, on: note), false, "not over another application")
                try s.perform(.switchBack, on: main)
                try s.settle { try s.held(WindowSceneContract.floatsOnTop, on: note) == true }
                s.expect(try s.held(WindowSceneContract.floatsOnTop, on: note), true, "with the application in front again")
            },
            ConformanceCase("aWindowOfTheGroupHidesWhileAnotherSceneIsInFront", proves: [
                Covered(WindowSceneContract.hidesWhenInactive),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                try s.start(application: { NotesApplication() })
                try s.perform(.activate, on: s.element("open"))
                s.settle { s.elements(ofType: WindowSceneContract.nodeType).count == 2 }
                guard let note = s.elements(ofType: WindowSceneContract.nodeType).last else { return s.fail("no second window") }
                let first = try s.element(ofType: WindowSceneContract.nodeType)
                try s.perform(.bringToFront, on: first)
                try s.settle { try s.held(VisualElementContract.isVisible, on: note) == true }
                s.expect(try s.held(VisualElementContract.isVisible, on: note), true, "its scene is initially in front")

                try s.perform(.activate, on: s.element("another"))
                s.settle { s.elements(ofType: SceneContract.nodeType).count == 2 }
                guard let second = s.elements(ofType: WindowSceneContract.nodeType)
                    .first(where: { $0.enclosing(type: .scene) !== note.enclosing(type: .scene) })
                else { return s.fail("no second scene") }
                try s.driver.withFixtureWindowPhases(for: [first, second, note]) {
                    try s.perform(.bringToFront, on: second)
                    try s.settle { try s.held(VisualElementContract.isVisible, on: note) == false }
                    s.expect(try s.held(VisualElementContract.isVisible, on: note), false, "another scene in front")

                    try s.perform(.bringToFront, on: first)
                    try s.settle { try s.held(VisualElementContract.isVisible, on: note) == true }
                    s.expect(try s.held(VisualElementContract.isVisible, on: note), true, "its scene in front again")
                    s.expect(s.elements(ofType: WindowSceneContract.nodeType).contains { $0 === note }, true,
                             "the same note window returns")
                }
            },
        ]
    }

    private static func holdsOverlay(_ member: ElementProperty<WindowSceneContract, Bool>,
                                     _ trait: TestedOverlayTrait) -> ConformanceCase {
        ConformanceCase("WindowScene.\(member.name).holdsTheNativeOverlayTrait", proves: [
            Covered(member),
        ], needs: [Covered(ButtonContract.clicked)]) { s in
            let enabled = State(wrappedValue: false)
            try s.start(application: { OverlayTraitApplication(enabled: enabled, trait: trait) })
            try s.perform(.activate, on: s.element("open-overlay"))
            s.settle { s.elements(ofType: WindowSceneContract.nodeType).count == 2 }
            let windows = s.elements(ofType: WindowSceneContract.nodeType)
            guard windows.count == 2 else { return s.fail("one control window and one owned test target") }
            let target = windows[1]
            try s.settle { try s.held(VisualElementContract.isVisible, on: target) == true }
            s.expect(try s.held(VisualElementContract.isVisible, on: target), true, "native target is visible")
            s.expect(try s.held(member, on: target), false, "ordinary native behavior before the trait")
            for wanted in [true, false] {
                try s.perform(.activate, on: s.element("change-overlay"))
                try s.settle { try s.held(member, on: target) == wanted }
                s.expect(try s.held(member, on: target), wanted, "the actual target takes the authored trait")
            }
        }
    }

    /// `member` of the window holds what its session writes, and what the tree changes it to.
    static func holds<Value: HostRepresentable & Sendable & Equatable>(
        _ member: ElementProperty<WindowSceneContract, Value>, _ first: Value, then second: Value,
        _ write: @escaping @Sendable (WindowSession, Value) -> Void
    ) -> ConformanceCase {
        ConformanceCase("WindowScene.\(member.name).holdsWhatItsSessionWritesAndChanges", proves: [
            Covered(member),
        ], needs: [Covered(ButtonContract.clicked)]) { s in
            let value = State(wrappedValue: first)
            s.start {
                SessionPage(beside: [Button("Change").onClicked { value.wrappedValue = second }.id("change")],
                            key: "\(value.wrappedValue)") { _, window in write(window, value.wrappedValue) }
            }
            let window = try s.element(ofType: WindowSceneContract.nodeType)
            try s.settle { try s.held(member, on: window) == first }
            s.expect(try s.held(member, on: window), first, "what its session wrote")

            try s.perform(.activate, on: s.element("change"))
            try s.settle { try s.held(member, on: window) == second }
            s.expect(try s.held(member, on: window), second, "what the tree changed it to")
        }
    }
}

private enum TestedOverlayTrait: Equatable, Sendable {
    case alwaysOnTop, excludesFromCapture, ignoresMouseEvents, isTransparent
}

private struct OverlayTraitApplication: App {
    let enabled: State<Bool>
    let trait: TestedOverlayTrait
    init() { self.init(enabled: State(wrappedValue: false), trait: .alwaysOnTop) }

    init(enabled: State<Bool>, trait: TestedOverlayTrait) {
        self.enabled = enabled
        self.trait = trait
    }

    var body: some Scene { OverlayTraitScene(enabled: enabled, trait: trait) }
}

private struct OverlayTraitScene: Scene {
    static let target = WindowType("conformance.overlay-trait")
    let enabled: State<Bool>
    let trait: TestedOverlayTrait

    var windows: Windows {
        let active = enabled.wrappedValue
        return Windows {
            WindowGroup(Self.target) { Window { Text("Overlay trait target") } }
                .alwaysOnTop(active && trait == .alwaysOnTop)
                .excludesFromCapture(active && trait == .excludesFromCapture)
                .ignoresMouseEvents(active && trait == .ignoresMouseEvents)
                .isTransparent(active && trait == .isTransparent)
        } main: {
            Window { OverlayTraitControls(enabled: enabled) }
        }
    }
}

private struct OverlayTraitControls: View {
    let enabled: State<Bool>
    @Environment private var scene: SceneSession

    var body: some View {
        let (enabled, scene) = (self.enabled, self.scene)
        return VStack {
            Button("Open target").onClicked { try await scene.openWindow(OverlayTraitScene.target) }.id("open-overlay")
            Button("Change trait").onClicked { enabled.wrappedValue.toggle() }.id("change-overlay")
        }
    }
}

/// A page saying each phase its window goes through.
struct WindowPhasePage: View {
    let log: Received<WindowPhase>

    @Environment private var window: WindowSession

    var body: some View {
        let (log, window) = (self.log, self.window)
        return Text("WindowScene")
            .onAppear { log.values.append(window.phase) }
            .onChange(of: window.phase) { log.values.append(window.phase) }
    }
}

/// An application whose scene opens a note's window beside its main one: of the note's kind, for the note's number,
/// floating over the others and hiding while another scene is in front - and opens another scene.
struct NotesApplication: App {
    /// The kind of a note's window.
    static let note = WindowType("conformance.note")

    var body: some Scene { NotesScene() }
}

/// The scene of `NotesApplication`.
struct NotesScene: Scene {
    var windows: Windows {
        Windows({
            WindowGroup(NotesApplication.note, for: Int.self) { number in NoteWindow(number: number.wrappedValue) }
                .floatsOnTop(true)
                .hidesWhenInactive(true)
        }, main: { MainNotesWindow() })
    }
}

/// The main window of `NotesApplication`, with the buttons that open note 7 and another scene.
struct MainNotesWindow: WindowScene {
    var page: any Page { NotesPage() }
}

/// The page of the main window.
struct NotesPage: View {
    @Environment private var scene: SceneSession
    @Environment private var application: ApplicationSession

    var body: some View {
        let (scene, application) = (self.scene, self.application)
        return VStack {
            Button("Open").onClicked { try await scene.openWindow(NotesApplication.note, value: 7) }.id("open")
            Button("Another").onClicked { try await application.openScene() }.id("another")
        }
    }
}

/// A note's window.
struct NoteWindow: WindowScene {
    let number: Int
    var page: any Page { Text("Note \(number)") }
}
