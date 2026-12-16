//
//  CoreLink.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore

/// A runtime's one line to the running SwiftOmniUI core; nothing else in a runtime calls it.
/// Design: docs/design/host/runtime.md#core-link
@_spi(Host) public struct CoreLink: Sendable {
    /// The line to the core running in this process.
    public init() {}

    // MARK: - Rendering

    /// Whether state changed since the last render.
    public var needsRender: Bool { HostBoundary.needsRender }

    /// Builds the patch against the generation the runtime holds.
    public func render(baseline: Int32) -> HostRender {
        HostBoundary.render(baseline: baseline)
    }

    // MARK: - The inspector

    /// The way the user's language is written, as the host last reported it.
    public var languageDirection: LayoutDirection { HostBoundary.languageDirection }

    /// Whether an inspector records.
    var inspecting: Bool { HostBoundary.inspecting }

    /// Tells the inspector what applying the message of `generation` cost: every scene's part by its key, then the
    /// whole.
    @MainActor
    func inspected(_ tally: RenderTally, generation: Int32) {
        var scenes: [String: Double] = [:]
        for (scene, spent) in tally.scenes {
            if case .manual(let name) = scene { scenes[name] = RenderTally.micros(spent) }
        }
        HostBoundary.inspected(
            generation: generation, scenes: scenes, apply: RenderTally.micros(ContinuousClock.now - tally.began),
            nodes: tally.nodes, made: tally.made)
    }

    // MARK: - Tally and code objects

    /// What this process's renders came to, available to an inspector or a test.
    public var tally: HostTally { HostBoundary.tally }

    /// The layout object a `CustomLayout` element arranges its children by, or nil where it has none.
    @MainActor public func customLayout(for element: ElementId) -> LayoutBox? {
        HostBoundary.customLayout(for: element)
    }

    /// The `.layoutValue` tags the element carries, by key identity.
    @MainActor public func layoutValues(for element: ElementId) -> [ObjectIdentifier: Any] {
        HostBoundary.layoutValues(for: element)
    }

    /// Draws a closure Canvas at the host's actual allocation. Static Canvas
    /// commands continue to arrive through the normal property patch.
    @MainActor public func canvasDrawing(for element: ElementId, size: Size) -> [DrawCommand]? {
        HostBoundary.canvasDrawing(for: element, size: size)
    }

    @MainActor public func shapePath(for element: ElementId, size: Size) -> [Double]? {
        HostBoundary.shapePath(for: element, size: size)
    }

    // MARK: - Events, jobs and acts

    /// Reports a native event and runs its handler.
    @discardableResult
    public func dispatch(_ handler: Int32, payload: [HostValue] = []) -> Bool {
        HostBoundary.dispatch(handler, payload: payload)
    }

    public func dispatchTextLayout(_ handler: Int32, report: TextLayoutReport) -> Bool {
        HostBoundary.dispatchTextLayout(handler, report: report)
    }

    /// Runs the jobs waiting on SwiftOmniUI's UI executor.
    @discardableResult
    public func runJobs() -> Int { HostBoundary.runJobs() }

    /// Registers the host's thread-safe post to its UI queue.
    public func postTurns(with post: (@Sendable () -> Void)?) { HostBoundary.postTurns(with: post) }

    /// Takes the act calls queued since the previous pump.
    public func takeActCalls() -> [HostActCall] { HostBoundary.takeActCalls() }

    /// Answers a performed act call with the values it came to.
    @discardableResult
    public func reply(_ completion: Int, with values: [HostValue]) -> Bool {
        HostBoundary.reply(completion, with: values)
    }

    /// Fails an act call this runtime could not perform.
    @discardableResult
    public func fail(_ completion: Int, reason: String) -> Bool {
        HostBoundary.fail(completion, reason: reason)
    }

    /// Raises an application event no control raises; answers how many heard it. Any thread.
    @discardableResult
    public func raise<Owner: ApplicationTier, each Value: HostRepresentable>(
        _ event: ElementEvent<Owner, (repeat each Value)>,
        _ value: repeat each Value
    ) -> Int {
        HostBoundary.raise(event, repeat each value)
    }

    /// Tells the core what this runtime realizes before its first render: its registry's elements and members,
    /// and every element of the library's but those it names `unrealized`.
    /// Design: docs/design/core/contracts.md#unrealized-names
    public func setRealization(_ registry: HostRealization, unrealized: Set<String>) {
        let library = Set(LibraryContracts.elements.map { $0.nodeType.name }).subtracting(unrealized)
        HostBoundary.setRealization(HostRealization(elements: library.union(registry.elements), members: registry.members))
    }

    // MARK: - The application, its scenes and its kept values

    /// Reports the appearance themed values resolve against.
    public func setColorScheme(_ scheme: ColorScheme) { HostBoundary.setColorScheme(scheme) }

    /// Reports the application's manifest.
    public func setApplicationInfo(_ info: HostApplicationInfo) {
        HostBoundary.setApplicationInfo(info)
    }

    /// Reports the user's locale.
    public func setLocaleInfo(_ info: HostLocaleInfo) { HostBoundary.setLocaleInfo(info) }

    /// Reports the application's lifecycle phase.
    public func setApplicationPhase(_ phase: ApplicationPhase) {
        HostBoundary.setApplicationPhase(phase)
    }

    /// Hands a platform scene to SwiftOmniUI before its first render.
    public func connectScene(
        restoring values: [String: HostValue] = [:], windows: [(kind: String, value: String?)] = []
    ) {
        HostBoundary.connectScene(restoring: values, windows: windows)
    }

    /// Reopens the first declared main window, retaining any other windows in its scene.
    public func reopenInitialWindow() -> String? { HostBoundary.reopenInitialWindow() }

    /// The window chosen by the launch policy after rendering the scene.
    public func initialWindowKey(in scene: String) -> String? { HostBoundary.initialWindowKey(in: scene) }

    /// Opens (or locates, if already open) the application's settings window.
    public func openSettingsWindow() -> (scene: String, windowKey: String)? {
        HostBoundary.openSettingsWindow()
    }

    /// The keys read from the platform's settings store before the first render.
    public var persistentKeys: [PersistentKey] { HostBoundary.persistentKeys }

    /// Hydrates the kept values found in the store.
    public func restorePersistent(_ values: [String: HostValue]) {
        HostBoundary.restorePersistent(values)
    }
}
