//
//  Renderer.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/16.
//

// The renderer: it holds the application, knows what changed since the last
// render, and renders the typed patch a host applies.
// Design: docs/design/core/render.md#one-renderer

import Synchronization

/// The one renderer: it holds the application and renders what changed for
/// the host, which calls in from the thread it draws on.
public final class Renderer: @unchecked Sendable {
    // Entered only from the host's UI thread, synchronously, so it is not isolated.
    // Design: docs/design/core/render.md#one-renderer

    /// The one renderer: a process has one host.
    public static let shared = Renderer()

    private var application: (any App)?
    private var dirty = true

    /// The states written since the last render, by storage identity. Behind
    /// `guarded`: a write may come from any thread.
    private var changed: Set<ObjectIdentifier> = []

    /// The dirty-marking epoch. A write marks every ancestor path above each of
    /// its live readers with this value; the clean walk reads a node as dirty
    /// only while its `dirtyEpoch` still equals the epoch it walked under. The
    /// walk advances the epoch under `guarded`, so the marks it consumed expire
    /// without a sweep and the next writes land on the new value. Starts at 1:
    /// `0` means a node has never been marked.
    /// Design: docs/design/core/incremental-invalidation.md
    var epoch = 1

    /// What each changed state is called, for `debugInfo()` and an inspector.
    private var names: [ObjectIdentifier: String] = [:]

    /// Whether a render was asked for without naming a state, which makes the next
    /// render build the whole tree.
    private var untracked = true
    private var textPreferencesChanged: Set<ObjectIdentifier> = []

    /// The transaction the next render runs under - what a `withAnimation` or
    /// `withTransaction` write left behind.
    private var pendingTransaction: Transaction?

    /// What the last root build read outside every element; a change to any of it
    /// builds the application again.
    /// Design: docs/design/core/render.md#three-roads
    private var rootReads: Set<ObjectIdentifier> = []

    /// How many live elements read each state, by storage identity. A write to a
    /// state nobody reads asks for nothing. Behind `guarded`.
    /// Design: docs/design/core/invalidation.md#live-readers
    private var readers: [ObjectIdentifier: Int] = [:]
    private struct WeakReader {
        weak var node: RenderedNode?
    }
    private var readingNodes: [ObjectIdentifier: [ObjectIdentifier: WeakReader]] = [:]

    /// The observation tokens builds armed, by identity. One is held so its id
    /// names it alone while a live element's reads keep it - a freed token's id
    /// could come back as another's and a model write would rebuild a view that
    /// never read it.
    /// Design: docs/design/core/state.md#an-observable-model
    private var observations: [ObjectIdentifier: ObservationToken] = [:]

    /// Whether a render is running: every write then goes on the books unasked.
    /// Design: docs/design/core/invalidation.md#writes-during-a-render
    private var rendering = false

    /// How many renders there have been - the tally's count.
    /// Design: docs/design/core/diagnostics.md#the-tally
    private(set) var renders = 0

    /// How many renders carried no patch - the tally's `empty`.
    private(set) var emptyRenders = 0

    /// How many writes asked for nothing because no live element read the state -
    /// the tally's `refused`.
    private(set) var refusedWrites = 0

    /// How many rendered nodes are alive - the tally's `alive`.
    private let _liveNodes = Atomic<Int>(0)

    var liveNodes: Int {
        _liveNodes.load(ordering: .relaxed)
    }

    func nodeBorn() {
        _liveNodes.wrappingAdd(1, ordering: .relaxed)
    }

    func nodeGone() {
        _liveNodes.wrappingSubtract(1, ordering: .relaxed)
    }

    let differ = Differ()

    /// The tree as the host is showing it, as far as this side knows.
    private var rendered: RenderedNode?

    /// Which render produced `rendered`. A host quoting any other generation gets
    /// the whole tree.
    /// Design: docs/design/core/render.md#generations-and-baseline
    private var generation: Int32 = 0

    /// How many renders in a row ended with the tree dirty again.
    private var selfDirtied = 0

    /// The streak that reads as a body writing the state it reads.
    /// Design: docs/design/core/render.md#self-dirtying-renders
    static let selfDirtyLimit = 16

    /// How many settle passes a render runs before its message leaves.
    /// Design: docs/design/core/render.md#handlers-in-the-message
    static let settleLimit = 3

    /// Guards what a pool thread can reach: the change bookkeeping, the readers, the
    /// act queue and the completions. What is taken out runs after it is released.
    /// Design: docs/design/core/render.md#one-renderer
    let guarded = Lock()

    /// Acts waiting for the host to take them (ActCall.swift).
    var actCalls: [ActCall] = []

    /// Continuations waiting for an act or an animation to finish, by negative id.
    /// Design: docs/design/core/acts.md#completion-ids
    var completions: [Int: (Reply) -> Void] = [:]
    var nextCompletionId = -1

    /// Resumes reported by the host that have not come back yet. Behind `guarded`.
    var resumes = 0

    /// How many handlers were told their act is over and have not run a line since;
    /// a test waits on it for a queue gone quiet.
    /// Design: docs/design/core/acts.md#awaiting-an-answer
    var resumesPending: Int { guarded.withLock { resumes } }

    /// Installs the UI thread's executor before anything here starts a task.
    /// Design: docs/design/core/concurrency.md#mainactor-on-every-platform
    private init() {
        UIThreadExecutor.install()
    }

    /// Registers the application. Called through `stateUIUseApp`.
    ///
    /// - Parameter application: the application, made once what an earlier
    ///   registration wrote into the application's session is forgotten.
    @_spi(Host) public func setApplication(_ application: @autoclosure () -> any App) {
        StandardEnvironment.app.forget()

        // A new application is a new tree: the old one is let go, and every element of
        // this one arrives.
        // Design: docs/design/core/render.md#a-new-application
        if let rendered {
            differ.forget(rendered)
            self.rendered = nil
        }

        unreading(rootReads)
        rootReads = []

        let application = application()
        self.application = application
        Renderer.name(statesOf: application)

        // One scene, waiting for the platform's first window (Scenes.swift).
        Scenes.shared.reset()

        setNeedsRender()
    }

    /// Names the application's own `@State` by their properties, once, since the
    /// application is never walked like a view.
    static func name(statesOf application: any App) {
        for child in Mirror(reflecting: application).children {
            if let label = child.label, let box = child.value as? StateBox {
                box.named(label)
            }
        }
    }

    /// Asks for a render without naming what changed, so the next render builds
    /// the whole tree. Safe from any thread; it wakes the host.
    @_spi(Host) public func setNeedsRender() {
        guarded.withLock {
            dirty = true
            untracked = true
        }

        // Outside the lock: the executor's lock is never taken inside this one.
        UIThreadExecutor.shared.askForTurn()
    }

    /// Native text reports change preference values, not authored view inputs.
    /// Refold the retained tree without rebuilding the application or reparsing text.
    func setNeedsTextPreferenceRender(for box: TextLayoutBox) {
        guarded.withLock {
            dirty = true
            textPreferencesChanged.insert(box.preferenceIdentity)
            markReadersDirty(box.preferenceIdentity)
        }
        UIThreadExecutor.shared.askForTurn()
    }

    func setNeedsAnchorPreferenceRender(for box: AnchorBox) {
        guarded.withLock {
            dirty = true
            textPreferencesChanged.insert(box.identity)
            markReadersDirty(box.identity)
        }
        UIThreadExecutor.shared.askForTurn()
    }

    /// Records that a state was read. While a view is built, the view becomes
    /// its reader; anywhere else it costs nearly nothing.
    ///
    /// - Returns: whether a build was open to record it.
    @discardableResult
    @_spi(Host) public func stateRead(_ state: AnyObject) -> Bool {
        ReadScope.note(ObjectIdentifier(state))
    }

    /// Records that a state was written and asks for a render that rebuilds only
    /// the views that read it. A state no live element reads asks for nothing.
    /// Safe from any thread; it wakes the host.
    @_spi(Host) public func stateChanged(_ state: AnyObject) {
        let id = ObjectIdentifier(state)

        // A write under `withAnimation` or `withTransaction` carries the
        // transaction the render runs under.
        let transaction = Transactions.current

        // Named while the object is in hand: a `@State` knows its property, anything
        // else is called by its type.
        let name = (state as? NamedState)?.origin

        let asked: Bool = guarded.withLock {
            guard rendering || readers[id] != nil else {
                refusedWrites += 1
                observations.removeValue(forKey: id)?.disarm()
                return false
            }

            dirty = true
            changed.insert(id)

            // Mark the paths to this state's live readers now, at the current
            // epoch, so the clean walk reaches them with an integer compare
            // instead of rebuilding the affected set from each reader's chain.
            markReadersDirty(id)

            // Native size reports can arrive after an animated state write but
            // before its render. They settle geometry; they must not replace
            // the animation the user attached to that same pending render.
            if let transaction, !transaction.isGeometryFeedback || pendingTransaction == nil {
                pendingTransaction = transaction
            }

            if let name = name {
                names[id] = name
            } else if names[id] == nil {
                names[id] = String(describing: type(of: state))
            }

            return true
        }

        if asked {
            UIThreadExecutor.shared.askForTurn()
        }
    }

    /// Counts one more live reader of each state - an element as it is made, or
    /// the root build.
    func reading(_ states: Set<ObjectIdentifier>) {
        guarded.withLock {
            for id in states {
                readers[id, default: 0] += 1
            }
        }
    }

    /// Counts one reader fewer of each state - the element that read them has gone.
    func unreading(_ states: Set<ObjectIdentifier>) {
        guarded.withLock {
            for id in states {
                guard let count = readers[id] else { continue }

                readers[id] = count > 1 ? count - 1 : nil

                // Nobody reads it now: an observation token's hold ends with it.
                if count == 1 { observations.removeValue(forKey: id)?.disarm() }
            }
        }
    }

    /// Holds an observation token a build armed, so its identity names it alone
    /// while a live element's reads keep it. `unreading` lets it go.
    func arm(_ token: ObservationToken) {
        guarded.withLock { observations[ObjectIdentifier(token)] = token }
    }

    /// Whether any live element reads this state - what a test asks.
    func isRead(_ state: AnyObject) -> Bool {
        guarded.withLock { readers[ObjectIdentifier(state)] != nil }
    }

    /// This index never owns a view. Entries leave with the exact read set that
    /// installed them, including a lazy row's closure reads as its window moves.
    func index(_ node: RenderedNode, adding: Set<ObjectIdentifier>, removing: Set<ObjectIdentifier>) {
        guard !adding.isEmpty || !removing.isEmpty else { return }
        let key = ObjectIdentifier(node)
        guarded.withLock {
            for state in removing {
                readingNodes[state]?[key] = nil
                if readingNodes[state]?.isEmpty == true { readingNodes[state] = nil }
            }
            for state in adding { readingNodes[state, default: [:]][key] = WeakReader(node: node) }
        }
    }

    func unindex(_ node: RenderedNode, reading states: Set<ObjectIdentifier>) {
        index(node, adding: [], removing: states)
    }

    /// Registers a newly born node as a live reader and indexes it in a single lock hold.
    func attachReader(_ node: RenderedNode, reading states: Set<ObjectIdentifier>) {
        guard !states.isEmpty else { return }
        let key = ObjectIdentifier(node)
        guarded.withLock {
            for state in states {
                readers[state, default: 0] += 1
                readingNodes[state, default: [:]][key] = WeakReader(node: node)
            }
        }
    }

    /// Updates a live node's reader counts and index entries in a single lock hold.
    func updateReader(
        _ node: RenderedNode,
        adding: Set<ObjectIdentifier>,
        removing: Set<ObjectIdentifier>
    ) {
        guard !adding.isEmpty || !removing.isEmpty else { return }
        let key = ObjectIdentifier(node)
        guarded.withLock {
            for state in removing {
                if let count = readers[state] {
                    readers[state] = count > 1 ? count - 1 : nil
                    if count == 1 { observations.removeValue(forKey: state)?.disarm() }
                }
                readingNodes[state]?[key] = nil
                if readingNodes[state]?.isEmpty == true { readingNodes[state] = nil }
            }
            for state in adding {
                readers[state, default: 0] += 1
                readingNodes[state, default: [:]][key] = WeakReader(node: node)
            }
        }
    }

    /// Unregisters a departing node's reads and preference indices in a single lock hold.
    func detachReader(
        _ node: RenderedNode,
        reading states: Set<ObjectIdentifier>,
        textPreference: ObjectIdentifier?,
        anchorPreferences: [ObjectIdentifier]
    ) {
        guard !states.isEmpty || textPreference != nil || !anchorPreferences.isEmpty else { return }
        let key = ObjectIdentifier(node)
        guarded.withLock {
            if let textPreference {
                readingNodes[textPreference]?[key] = nil
                if readingNodes[textPreference]?.isEmpty == true { readingNodes[textPreference] = nil }
            }
            for anchor in anchorPreferences {
                readingNodes[anchor]?[key] = nil
                if readingNodes[anchor]?.isEmpty == true { readingNodes[anchor] = nil }
            }
            for state in states {
                if let count = readers[state] {
                    readers[state] = count > 1 ? count - 1 : nil
                    if count == 1 { observations.removeValue(forKey: state)?.disarm() }
                }
                readingNodes[state]?[key] = nil
                if readingNodes[state]?.isEmpty == true { readingNodes[state] = nil }
            }
        }
    }

    /// Marks every ancestor path above each live reader of `state` as dirty for
    /// the current epoch, climbing up from each reader until it reaches a node
    /// already marked this epoch - so the cost is the union of the changed paths,
    /// not readers x depth, and it repeats nothing. Called with `guarded` held.
    /// Design: docs/design/core/incremental-invalidation.md
    func markReadersDirty(_ state: ObjectIdentifier) {
        guard let entries = readingNodes[state] else { return }
        for entry in entries.values {
            guard let node = entry.node else { continue }
            var next: RenderedNode? = node
            while let current = next, current.dirtyEpoch != epoch {
                current.dirtyEpoch = epoch
                next = current.parent
            }
        }
    }

    /// Starts a clean walk: hands back the epoch under which this render's causes
    /// were marked, then advances it so any later write - the handlers the walk
    /// fires included - marks the next one. Behind `guarded`.
    func beginWalk() -> Int {
        guarded.withLock {
            let walked = epoch
            epoch &+= 1
            return walked
        }
    }

    /// What the next render will act on - for tests driving a differ of their own.
    var pendingChanges: Set<ObjectIdentifier> { guarded.withLock { changed } }
    var pendingTextPreferences: Set<ObjectIdentifier> { guarded.withLock { textPreferencesChanged } }

    /// What those changes are called, for the same tests.
    var pendingNames: [ObjectIdentifier: String] { guarded.withLock { names } }

    /// Whether a render was asked for without naming a state - for tests.
    var hasUntrackedCause: Bool { guarded.withLock { untracked } }

    /// Puts the bookkeeping back to "nothing has changed", for a test's start.
    func clearInvalidation() {
        guarded.withLock {
            dirty = false
            changed.removeAll()
            names.removeAll()
            untracked = false
            textPreferencesChanged = []
            pendingTransaction = nil
        }
    }

    /// Whether anything has changed since the last render. The host polls this
    /// rather than being called back, so nothing here calls into the host.
    public var needsRender: Bool { guarded.withLock { dirty } }

    /// Renders the patch against `baseline`, the generation the host holds;
    /// any other baseline gets the whole tree.
    /// Design: docs/design/core/render.md#generations-and-baseline
    func renderHost(baseline: Int32) -> HostRender {
        // The first render is complete although both sides agree at zero.
        let describeAll = baseline != generation || rendered == nil

        // Taken and cleared in one locked step, so a write landing during this render
        // asks for the next one.
        // Design: docs/design/core/render.md#taking-the-changes
        let (changedNow, untrackedNow, namesNow, transactionNow, textPreferencesNow):
            (Set<ObjectIdentifier>, Bool, [ObjectIdentifier: String], Transaction?, Set<ObjectIdentifier>) = guarded.withLock {
            let taken = (changed, untracked, names, pendingTransaction, textPreferencesChanged)
            changed.removeAll()
            names.removeAll()
            untracked = false
            textPreferencesChanged = []
            dirty = false
            pendingTransaction = nil
            rendering = true
            return taken
        }

        differ.transaction = transactionNow

        // Taken once: naming a build must never reach a lock.
        differ.named = namesNow

        let walks = rendered != nil && !describeAll && !untrackedNow
            && rootReads.isDisjoint(with: changedNow)

        // What an inspector is told: the road, the causes and the timings.
        let inspecting = Inspection.recording
        let began: ContinuousClock.Instant? = inspecting ? .now : nil

        if inspecting {
            var causes = Set(changedNow.map { namesNow[$0] ?? "state" }).sorted()

            if untrackedNow {
                causes.append("a render asked for without naming a state")
            }

            Inspection.begin(road: describeAll ? .complete : (walks ? .walk : .build), causes: causes)
        }

        differ.arena.beginFrame()

        let rootNode: RenderedNode

        if let current = rendered, walks {
            // The clean walk: every cause named its state and none was a root read.
            // Design: docs/design/core/render.md#three-roads
            rootNode = differ.revisitSlot(current, changed: changedNow, refreshPreferences: textPreferencesNow)
        } else {
            let (built, reads) = ReadScope.observed { root }

            // The root build is a reader too.
            unreading(rootReads)
            reading(reads)
            rootReads = reads
            differ.animation = built.animation

            rootNode = differ.reconcileSlot(
                rendered,
                with: built.tree,
                describeAll: describeAll,
                changed: changedNow)
        }

        rendered = rootNode
        generation &+= 1

        // Zero is the host's "start over"; a wrapped counter skips it.
        if generation == 0 { generation = 1 }

        renders += 1

        // A streak of renders left dirty is a body writing what it reads: reported, and
        // the pending change dropped once.
        // Design: docs/design/core/render.md#self-dirtying-renders
        let dirtiedMeanwhile: Bool = guarded.withLock {
            rendering = false
            return dirty
        }

        if dirtiedMeanwhile {
            selfDirtied += 1

            if selfDirtied >= Renderer.selfDirtyLimit {
                clearInvalidation()
                selfDirtied = 0
                report(SwiftOmniUIError(message: """
                    A view writes state while it is being built - every one of \
                    \(Renderer.selfDirtyLimit) consecutive renders ended with the \
                    tree dirty again. A body reads state; a handler writes it. \
                    The pending change was dropped to stop the render loop.
                    """))
            }
        } else {
            selfDirtied = 0
        }

        // The handlers the walk found run now, and what they write is coalesced directly
        // into the same `SlotArena` frame in O(1), up to `settleLimit` passes.
        // Design: docs/design/core/render.md#handlers-in-the-message
        for _ in 0..<Renderer.settleLimit {
            let handlers = differ.takeFired()

            if handlers.isEmpty {
                break
            }

            for handler in handlers {
                run(handler)
            }

            let (wrote, wroteUntracked, wroteNames, wroteTextPreferences, settlingTransaction) = guarded.withLock {
                let taken = (changed, untracked, names, textPreferencesChanged, pendingTransaction)
                changed.removeAll()
                names.removeAll()
                untracked = false
                textPreferencesChanged = []
                pendingTransaction = nil
                dirty = false
                rendering = true
                return taken
            }

            // Nothing they wrote is read anywhere.
            if wrote.isEmpty && !wroteUntracked && wroteTextPreferences.isEmpty {
                guarded.withLock { rendering = false }
                break
            }

            differ.named = wroteNames
            differ.transaction = settlingTransaction ?? transactionNow

            let settled: RenderedNode

            if let current = rendered, !wroteUntracked, rootReads.isDisjoint(with: wrote) {
                settled = differ.revisitSlot(current, changed: wrote, refreshPreferences: wroteTextPreferences)
            } else {
                let (built, reads) = ReadScope.observed { root }

                unreading(rootReads)
                reading(reads)
                rootReads = reads
                differ.animation = built.animation

                settled = differ.reconcileSlot(
                    rendered, with: built.tree, changed: wrote)
            }

            guarded.withLock { rendering = false }

            rendered = settled
        }

        let described = began.map { Inspection.micros(since: $0) } ?? 0
        let finalRoot = rendered!
        let isEmpty = !describeAll && differ.arena.dirtySlots.isEmpty

        if isEmpty {
            emptyRenders += 1
        }

        let message = HostRender(
            generation: generation,
            complete: describeAll,
            rootSlot: finalRoot.slot,
            arena: differ.arena,
            dirtySlots: differ.arena.dirtySlots,
            dirtyEpoch: differ.arena.currentDirtyEpoch,
            isEmpty: isEmpty)

        // A render the inspector's own state alone caused is not kept, whichever road
        // it took.
        // Design: docs/design/core/diagnostics.md#the-inspector
        if inspecting {
            let own = !changedNow.isEmpty && !untrackedNow
                && changedNow.isSubset(of: Inspection.ownStates)

            Inspection.end(generation: generation, describe: described, keep: !own)
        }

        // Handlers found with no pass left are queued, not started: started now, their
        // writes would land after the host's look for work.
        // Design: docs/design/core/render.md#handlers-in-the-message
        for handler in differ.takeFired() {
            queue(handler)
        }

        return message
    }

    /// The whole tree and its animation, read in one scope, so whatever
    /// they read lands in `rootReads`.
    private var root: (tree: Node, animation: Animation) {
        guard let application = application else {
            return (Renderer.unregistered, .none)
        }

        // The application is the root and its open scenes its children.
        let session = StandardEnvironment.app
        let authored = Carry(application)
        let tree = onMain { Scenes.shared.tree(of: authored.value) }

        return (tree, session.animation)
    }

    /// Shown until an application registers, in the shape a real one has.
    private static var unregistered: Node {
        var label = Node(contract: TextContract.self)
        label.write(TextElementContract.text, "SwiftOmniUI: no application registered")

        let page = Node(contract: PageContract.self, children: [label])
        let main = Node(contract: WindowSceneContract.self, id: SceneElement.mainKey, children: [page])
        let scene = Node(contract: SceneContract.self, id: "1", children: [main])

        return Node(contract: AppContract.self, children: [scene])
    }
}
