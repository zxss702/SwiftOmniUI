//
//  HostBoundary.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// The typed boundary for a Swift host in this process: the renderer's sparse patch
// as it is.
// Design: docs/design/core/README.md#the-typed-boundary

/// Operations a native Swift host performs on the SwiftOmniUI runtime.
@_spi(Host) public enum HostBoundary {
    /// Whether state changed since the last render.
    public static var needsRender: Bool { Renderer.shared.needsRender }

    /// Updates the appearance used to resolve themed values before rendering.
    public static func setColorScheme(_ scheme: ColorScheme) {
        update(StandardEnvironment.appInfo, \.colorScheme, scheme)
    }

    /// Replaces the standard application-manifest report used by builds.
    public static func setApplicationInfo(_ info: HostApplicationInfo) {
        let app = StandardEnvironment.appInfo
        update(app, \.name, info.name)
        update(app, \.packageName, info.packageName)
        update(app, \.versionString, info.versionString)
        update(app, \.buildString, info.buildString)
    }

    /// Replaces the standard locale report.
    public static func setLocaleInfo(_ info: HostLocaleInfo) {
        let locale = StandardEnvironment.locale
        update(locale, \.language, info.language)
        update(locale, \.region, info.region)
        update(locale, \.name, info.name)
        update(locale, \.timeZone, info.timeZone)
        update(locale, \.uses24HourClock, info.uses24HourClock)
        update(locale, \.firstDayOfWeek, info.firstDayOfWeek)
        update(locale, \.isMetric, info.isMetric)
        update(locale, \.layoutDirection, info.layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight)
    }

    /// The way the user's language is written, as the host last reported it.
    public static var languageDirection: LayoutDirection {
        StandardEnvironment.locale.layoutDirection
    }

    /// Hands a platform-created scene to SwiftOmniUI before its first render.
    ///
    /// The first call claims the scene prepared when the application was
    /// registered. Every later call creates another independent scene. Values
    /// restored by the platform land before that scene builds, so
    /// `@State(sceneKey:)` never briefly exposes its declared default.
    public static func connectScene(
        restoring values: [String: HostValue] = [:], windows: [(kind: String, value: String?)] = []
    ) {
        Scenes.shared.connected(restoring: values, windows: windows)
    }

    /// Reopens the first declared main window in an existing scene; its scene key identifies the native target.
    public static func reopenInitialWindow() -> String? {
        Scenes.shared.reopenInitialWindow()
    }

    /// The window selected by the most recent launch request after the tree settled.
    public static func initialWindowKey(in scene: String) -> String? {
        Scenes.shared.record(id: scene)?.activationWindowKey
    }

    /// Updates the process-wide application session from native lifecycle.
    public static func setApplicationPhase(_ phase: ApplicationPhase) {
        update(StandardEnvironment.app, \.phase, phase)
    }

    /// Writes a report's field where it differs, so a report that repeats itself asks for no render.
    /// Design: docs/design/types/environment.md#a-report-that-repeats-itself
    private static func update<Provider: AnyObject, Value: Equatable>(
        _ provider: Provider, _ field: ReferenceWritableKeyPath<Provider, Value>, _ value: Value
    ) {
        if provider[keyPath: field] != value { provider[keyPath: field] = value }
    }

    /// The typed keys the host reads before the first application render: what
    /// the application lists, every key a kept state has claimed, and the
    /// manifest's own key - whose value names the keys a claimed state kept
    /// under last launch, which are then read too.
    public static var persistentKeys: [PersistentKey] {
        var keys = StandardEnvironment.app.persistentKeys
        for key in PersistentStore.shared.listed where !keys.contains(key) {
            keys.append(key)
        }
        return keys
    }

    /// Hydrates values found in the native store before the first render.
    public static func restorePersistent(_ values: [String: HostValue]) {
        PersistentStore.shared.hydrate(
            values.sorted { $0.key < $1.key }.map { (name: $0.key, value: $0.value) })
    }

    /// Installs the desktop preferences backend without making the core depend on Foundation.
    public static func usePersistentStore(
        read: @escaping @Sendable (PersistentKey) -> PropValue?,
        write: @escaping @Sendable (PersistentKey, PropValue) -> Void
    ) {
        PersistentStore.shared.useStore(read: read, write: write)
    }

    public static func persistentUsesDefaults(_ name: String) -> Bool {
        PersistentStore.shared.usesDefaults(name)
    }

    /// Builds and returns a typed patch against the generation the host holds.
    public static func render(baseline: Int32) -> HostRender {
        Renderer.shared.renderHost(baseline: baseline)
    }

    /// What this process's renders came to, for a host that prints the tally.
    public static var tally: HostTally {
        let renderer = Renderer.shared
        return HostTally(
            renders: renderer.renders, empty: renderer.emptyRenders,
            refused: renderer.refusedWrites, alive: renderer.liveNodes)
    }

    /// The layout object a `CustomLayout` element arranges its children by,
    /// or nil where the element has none. A host asks this where it lays out.
    @MainActor public static func customLayout(for element: ElementId) -> LayoutBox? {
        Renderer.shared.codeObjects(for: element)?.layout
    }

    /// The `.layoutValue` tags the element of `element` carries, by key
    /// identity - what a host reads building its `LayoutSubview`s.
    @MainActor public static func layoutValues(
        for element: ElementId
    ) -> [ObjectIdentifier: Any] {
        Renderer.shared.codeObjects(for: element)?.values ?? [:]
    }

    /// The custom shape's curves at its allocated size, or nil for a static Path.
    @MainActor public static func shapePath(for element: ElementId, size: Size) -> [Double]? {
        Renderer.shared.shapePath(for: element, size: size)
    }

    /// The drawing of a closure Canvas at its allocated size, or nil for an
    /// ordinary Canvas whose commands came through its drawable property.
    @MainActor public static func canvasDrawing(for element: ElementId, size: Size) -> [DrawCommand]? {
        Renderer.shared.canvasDrawing(for: element, size: size)
    }

    /// Reports a native event and runs its handler on SwiftOmniUI's UI executor.
    @discardableResult
    public static func dispatch(_ handler: Int32, payload: [HostValue] = []) -> Bool {
        EventBuffer.current = payload
        return Renderer.shared.dispatch(Int(handler))
    }

    /// Dispatches a typed `TextLayoutReport` directly without round-tripping
    /// every glyph rectangle and slice string through nested `PropValue` trees.
    public static func dispatchTextLayout(_ handler: Int32, report: TextLayoutReport) -> Bool {
        EventBuffer.current = []
        EventBuffer.textLayout = report
        defer { EventBuffer.textLayout = nil }
        return Renderer.shared.dispatch(Int(handler))
    }

    /// Raises an event of the application's - one no control raises - with
    /// the values its contract declares, as the platform reported them: every
    /// `HostEvents.on` subscription to the member hears them, each handler
    /// queued on this library's executor for the next `runJobs`. Typed at the
    /// call: the values are the member's, so a raise of another shape does not
    /// compile.
    ///
    ///     HostBoundary.raise(GalleryContract.batteryChanged, level, charging)
    ///
    /// - Parameters:
    ///   - event: the member, written with its contract.
    ///   - value: what it carries, in the order its contract declares.
    /// - Returns: how many subscriptions heard it - a raise nobody hears is
    ///   an ordinary zero.
    @discardableResult
    public static func raise<Owner: ApplicationTier, each Value: HostRepresentable>(
        _ event: ElementEvent<Owner, (repeat each Value)>,
        _ value: repeat each Value
    ) -> Int {
        HostEvents.dispatch(event.token.name, MemberValues.encode(repeat each value))
    }

    /// Tells the core what this host realizes - its `Registry.realization` -
    /// replacing what it said before. Until a host says, the core knows of
    /// nothing realized.
    ///
    /// - Parameter realization: the elements and members this host realizes.
    public static func setRealization(_ realization: HostRealization) {
        HostRealizations.current = realization
    }

    /// Whether this host makes a view for an element.
    ///
    /// - Parameter contract: the element's contract.
    /// - Returns: whether the host said it realizes the element.
    public static func realizes(_ contract: any ElementContract.Type) -> Bool {
        HostRealizations.current.elements.contains(contract.nodeType.name)
    }

    /// Whether this host realizes a property, on any element.
    ///
    /// - Parameter member: the property, written with its contract.
    /// - Returns: whether the host said it realizes the property.
    public static func realizes<Owner: Contract, Value>(_ member: ElementProperty<Owner, Value>) -> Bool {
        HostRealizations.current.members.contains { $0.owner == Owner.name && $0.member == member.name }
    }

    /// Whether this host raises an event, on any element.
    ///
    /// - Parameter member: the event, written with its contract.
    /// - Returns: whether the host said it raises the event.
    public static func realizes<Owner: Contract, Payload>(_ member: ElementEvent<Owner, Payload>) -> Bool {
        HostRealizations.current.members.contains { $0.owner == Owner.name && $0.member == member.name }
    }

    /// Runs jobs waiting on SwiftOmniUI's UI executor on the calling thread.
    @discardableResult
    public static func runJobs() -> Int { stateUIRunJobs() }

    /// Runs host work outside the current job drain, if one is active.
    @MainActor public static func afterJobs(_ work: @escaping @MainActor @Sendable () -> Void) {
        UIThreadExecutor.shared.afterJobs(work)
    }

    /// Registers a thread-safe post to the host's UI queue. The callback only
    /// schedules a turn; the UI thread drains jobs and applies changes.
    public static func postTurns(with post: (@Sendable () -> Void)?) {
        UIThreadExecutor.shared.postTurns(with: post)
    }

    /// Jobs, acts or state changes waiting for a host turn.
    public static var wantsTurn: Bool {
        UIThreadExecutor.shared.pendingCount > 0 || Renderer.shared.actCallsPending > 0
            || Renderer.shared.needsRender
    }

    /// Takes the act calls queued since the previous host pump, in the order
    /// the application made them.
    public static func takeActCalls() -> [HostActCall] {
        Renderer.shared.takeActCalls().map(HostActCall.init)
    }

    /// Answers a performed act call with the values it came to.
    ///
    /// The awaiting `stateUICall` resumes with exactly these values - none
    /// for an act that returns nothing.
    ///
    /// - Parameters:
    ///   - completion: The negative id the act call carried.
    ///   - values: What the act came to, in the order it declares them.
    /// - Returns: Whether a caller still waited under that id.
    @discardableResult
    public static func reply(_ completion: Int, with values: [HostValue]) -> Bool {
        guard completion < 0 else { return false }
        ReplyBuffer.current = .finished(values)
        return Renderer.shared.dispatch(completion)
    }

    /// Fails an act call the host could not perform.
    ///
    /// The awaiting `stateUICall` throws `SwiftOmniUIError` carrying `reason`.
    ///
    /// - Parameters:
    ///   - completion: The negative id the act call carried.
    ///   - reason: Why the host could not perform it.
    /// - Returns: Whether a caller still waited under that id.
    @discardableResult
    public static func fail(_ completion: Int, reason: String) -> Bool {
        guard completion < 0 else { return false }
        ReplyBuffer.current = .failed(reason)
        return Renderer.shared.dispatch(completion)
    }
}
