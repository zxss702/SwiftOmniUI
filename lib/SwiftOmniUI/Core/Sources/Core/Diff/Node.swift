//
//  Node.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/16.
//

// The tree an author writes: a `Node` is one element as written this render and
// is thrown away after it. Its key and handler ids belong to the element it
// describes (Tree.swift).
// Design: docs/design/core/identity-and-diffing.md#keys

/// A value in SwiftOmniUI's tree and at the host boundary. `.themed` stays in the
/// renderer until it picks the half in force.
public enum PropValue: Equatable, Sendable {
    /// Text someone wrote - a label's words, a placeholder, a url, an SVG path. A
    /// closed vocabulary is `.enumeration`, a name is `.name`, and a value with
    /// parts is `.values`.
    case string(String)

    /// One member of a closed vocabulary, as its number (the vocabularies under Types) - a bit
    /// set such as `FontAttributes` too.
    case enumeration(Int32)

    /// A value that is not there, said out loud: for a position in an act's
    /// arguments or in a list, where absence cannot be left out.
    case nothing

    /// A name from an open vocabulary - a style key, a visual state, a font family,
    /// a radio group. It crosses as the session's number for it.
    case name(String)

    /// A number. Everything numeric crosses as a Double.
    case number(Double)

    /// True or false.
    case bool(Bool)

    /// A fixed-length list of numbers - a structured value such as `EdgeInsets`, as
    /// left, top, right, bottom.
    case numbers([Double])

    /// A list of strings. What a Picker is given to choose from.
    case strings([String])

    /// Bytes as they stand - a file's contents read or written.
    case bytes([UInt8])

    /// A colour: four sRGB channels from 0 to 255, alpha included (Color.swift).
    case color(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8)

    /// A list of values of any kind, for a value whose parts differ in shape - a
    /// brush (Brush.swift).
    case values([PropValue])

    /// A value with a half for each color scheme, resolved by the differ as the element is
    /// built. Never handed to a host.
    /// Design: docs/design/core/identity-and-diffing.md#themes
    indirect case themed(light: PropValue, dark: PropValue)

    /// Whether this value has components a host may animate; a host snaps any pair
    /// it cannot interpolate.
    var moves: Bool {
        switch self {
        case .number, .color, .numbers, .values: true
        default: false
        }
    }

    /// Which kind of value this is where the value itself says: a colour.
    var kind: AnimationValues {
        switch self {
        case .color, .values: .colour
        default: []
        }
    }

    /// Whether this value has a half for each color scheme anywhere in it.
    var isThemed: Bool {
        switch self {
        case .themed: true
        case .values(let values): values.contains { $0.isThemed }
        default: false
        }
    }

    /// This value with the half in force picked - a read of the color scheme. `scheme` is the one an element's own
    /// environment says (`.colorScheme(.dark)` on a subtree, as SwiftUI resolves its dynamic colors there); nil reads
    /// the appearance the host reports.
    /// The conformance harness uses the same resolution for its expected native values.
    @_spi(Host) public func resolvingColorScheme(in scheme: ColorScheme? = nil) -> PropValue {
        switch self {
        case .themed(let light, let dark):
            ((scheme ?? StandardEnvironment.appInfo.colorScheme) == .dark ? dark : light).resolvingColorScheme(in: scheme)
        case .values(let values):
            .values(values.map { $0.resolvingColorScheme(in: scheme) })
        default:
            self
        }
    }

    /// The text, when this value is text - nil for any other kind. What an
    /// `onEvent` handler reads a TextField's new text with, and what the few
    /// places that read a property back off a node use.
    public var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// The number, when this value is one - nil for any other kind, so text is
    /// never read as a quantity.
    public var number: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    /// The member's number, when this value is one of a closed vocabulary -
    /// nil for any other kind, including a plain number, so nothing reads a
    /// font size as an alignment.
    public var enumeration: Int32? {
        if case .enumeration(let value) = self { return value }
        return nil
    }

    /// The name, when this value is one - nil for any other kind, text included.
    public var name: String? {
        if case .name(let value) = self { return value }
        return nil
    }

    /// The number as a whole one, when this value is a number - what an index
    /// or a position payload is read with. Rounds nothing: 2.0 answers 2, and
    /// text answers nil.
    public var int: Int? {
        if case .number(let value) = self { return Int(value) }
        return nil
    }

    /// True or false, when this value is one - nil for any other kind.
    public var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    /// The list of numbers, when this value is one - a frame report's eight
    /// coordinates, a selection's positions, a point's pair.
    public var numbers: [Double]? {
        if case .numbers(let value) = self { return value }
        return nil
    }

    /// The list of strings, when this value is one - what a Picker is given to
    /// choose from.
    public var strings: [String]? {
        if case .strings(let value) = self { return value }
        return nil
    }

    /// The bytes, when this value is a run of them - a file's contents.
    public var bytes: [UInt8]? {
        if case .bytes(let value) = self { return value }
        return nil
    }

    /// The four channels, when this value is a colour - nil for any other
    /// kind, so nothing mistakes a number for one.
    public var color: (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8)? {
        if case .color(let red, let green, let blue, let alpha) = self {
            return (red: red, green: green, blue: blue, alpha: alpha)
        }
        return nil
    }

    /// The values, when this value is a list of them - see `.values`.
    public var values: [PropValue]? {
        if case .values(let value) = self { return value }
        return nil
    }
}

extension [PropValue] {
    /// The value at `index`, or nil when the list is shorter - how a value of an
    /// application's own reads the parts it crossed as:
    ///
    ///     init?(propValue: PropValue) {
    ///         guard let parts = propValue.values,
    ///               let latitude = parts.value(0)?.number,
    ///               let longitude = parts.value(1)?.number else { return nil }
    ///
    ///         self.init(latitude: latitude, longitude: longitude)
    ///     }
    public func value(_ index: Int = 0) -> PropValue? {
        indices.contains(index) ? self[index] : nil
    }
}

/// What a SwiftOmniUI event runs. It may await, and usually does not:
///
///     Button("Save").onClicked { saved = true }
///     Button("Open").onClicked { path.append(.details) }
///
/// It runs on `@MainActor`, the UI thread's actor: a handler that never awaits
/// finishes before the event returns, and one that awaits resumes in a later
/// turn. What it throws is reported to the host.
public typealias EventHandler = nonisolated(nonsending) () async throws -> Void

/// What an internal engine event that never suspends runs directly on the UI thread,
/// without spawning a Swift Concurrency `Task` or draining the executor queue.
typealias SyncEventHandler = () -> Void

/// What an event that carries values runs - one parameter for each, in the order
/// the event declares them. An event with nothing to say takes an `EventHandler`.
///
///     TextField("").onTextChanged { text in query = text }
///     .onEvent(NotesContract.batteryChanged) { level, charging in … }
public typealias ValueEventHandler<each Value> = nonisolated(nonsending) (repeat each Value) async throws -> Void

/// One element of the UI tree: its type, properties, children and handlers.
///
/// Every element ends up as one, made from its contract, and a `Node` is itself
/// an `Element`, so one goes into any builder - which is how an application
/// describes a control it registered with a host:
///
///     struct Marker: View {
///         var node = Node(contract: MarkerContract.self)
///
///         func title(_ value: String) -> Self {
///             setValue(MarkerContract.title, value)
///         }
///     }
///
/// A type no host resolves draws the unknown-control marker rather than hiding
/// the rest of the interface.
public struct Node {
    /// Inherited members retained for content built after its parent was written.
    struct InheritedMember: Equatable {
        let owner: ObjectIdentifier
        let value: PropValue
        var isDefault = false
    }

    /// A transparent fragment's content before it is expanded. Node modifiers keep this
    /// source, so a lazy container can still ask for individual rows through them.
    enum LazyContent {
        case rows(any LazyRows)
        case elements([Element])
    }

    /// A page `.navigationDestination(item:)` presents while its item is set.
    /// Design: docs/design/views/pages.md#navigation-destinations
    struct ItemDestination {
        /// The pushed page's node, or nil while the item is nil.
        var make: () -> Node?

        /// What a way back off the pushed page runs - clears the item.
        var dismiss: @Sendable () -> Void
    }

    /// CoW storage for cold per-node modifiers so common leaves and stacks stay ~88 bytes.
    final class RareStorage {
        var lazyIdentity: String?
        var lazyGridSectionLayout: LazyVGridSectionLayout?
        var buildLazyGridSection: ((LazyVGridSectionLayout) -> Node)?
        var aim: AimBox?
        var environments: [(key: ObjectIdentifier, object: AnyObject)] = []
        var environmentValues = EnvironmentValues()
        var focusedValues = FocusedValues()
        var sceneFocusedValues = FocusedValues()
        var session: ElementSession?
        var inheritedMembers: [Prop: InheritedMember] = [:]
        var distributedClone: (() -> Node)?
        var lazyContent: LazyContent?
        var lazyWindow: ObjectIdentifier?
        var lazyRequestWindow: ObjectIdentifier?
        var lazyRequestGenerationValue: (() -> Int)?
        var lazyProducer: (([String: String]) -> [Node])?
        var lazyRowReadings: LazyRowReadings?
        var lazyRows: HostLazySource?
        var lazyRequestGeneration: Int?
        var events: [Event: EventHandler] = [:]
        var syncEvents: [Event: SyncEventHandler] = [:]
        var animation: AnimationPlan?
        var watches: [Watch] = []
        var created: [EventHandler] = []
        var destroying: [EventHandler] = []
        var tasks: [TaskDeclaration] = []
        var destinations: [ObjectIdentifier: (Any) -> Node] = [:]
        var itemDestination: ItemDestination?
        var preferenceSeeds: [PreferenceSeed] = []
        var anchorBoxes: [AnchorBox] = []
        var tapGestures: [(count: Int, explicit: Bool, handler: EventHandler)] = []
        var preferenceObservers: [PreferenceObserver] = []
        var preferenceTransforms: [PreferenceTransform] = []
        var preferenceLayer: PreferenceLayerSpec?
        var textRenderer: (any TextRenderer)?
        var textLayoutBox: TextLayoutBox?
        var customLayout: LayoutBox?
        var canvas: CanvasBox?
        var shapePath: ((Size) -> [Double])?
        var layoutValues: [ObjectIdentifier: Any] = [:]
        var keptState: [Stateful] = []

        init() {}

        func copy() -> RareStorage {
            let clone = RareStorage()
            clone.lazyIdentity = lazyIdentity
            clone.lazyGridSectionLayout = lazyGridSectionLayout
            clone.buildLazyGridSection = buildLazyGridSection
            clone.aim = aim
            clone.environments = environments
            clone.environmentValues = environmentValues
            clone.focusedValues = focusedValues
            clone.sceneFocusedValues = sceneFocusedValues
            clone.session = session
            clone.inheritedMembers = inheritedMembers
            clone.distributedClone = distributedClone
            clone.lazyContent = lazyContent
            clone.lazyWindow = lazyWindow
            clone.lazyRequestWindow = lazyRequestWindow
            clone.lazyRequestGenerationValue = lazyRequestGenerationValue
            clone.lazyProducer = lazyProducer
            clone.lazyRowReadings = lazyRowReadings
            clone.lazyRows = lazyRows
            clone.lazyRequestGeneration = lazyRequestGeneration
            clone.events = events
            clone.syncEvents = syncEvents
            clone.animation = animation
            clone.watches = watches
            clone.created = created
            clone.destroying = destroying
            clone.tasks = tasks
            clone.destinations = destinations
            clone.itemDestination = itemDestination
            clone.preferenceSeeds = preferenceSeeds
            clone.anchorBoxes = anchorBoxes
            clone.tapGestures = tapGestures
            clone.preferenceObservers = preferenceObservers
            clone.preferenceTransforms = preferenceTransforms
            clone.preferenceLayer = preferenceLayer
            clone.textRenderer = textRenderer
            clone.textLayoutBox = textLayoutBox
            clone.customLayout = customLayout
            clone.canvas = canvas
            clone.shapePath = shapePath
            clone.layoutValues = layoutValues
            clone.keptState = keptState
            return clone
        }
    }

    private enum Flag {
        static let explicitFontBasis: UInt8 = 1 << 0
        static let frameWrapper: UInt8 = 1 << 1
        static let wrapsFragmentChildren: UInt8 = 1 << 2
        static let stopsFragmentDistribution: UInt8 = 1 << 3
        static let strokeUsesForeground: UInt8 = 1 << 4
        static let strokeBorderUsesForeground: UInt8 = 1 << 5
        static let forEachIdentity: UInt8 = 1 << 6
    }

    /// The element's SwiftOmniUI type token, such as `.text`,
    /// `.vStack`, or an application's own registered type.
    public internal(set) var type: NodeType

    /// Who this element is, when the author says so - `.id("row-7")`. An element that
    /// keeps its key keeps its control, with its focus, caret and scroll offset;
    /// a collection's rows need one.
    public var id: String?

    /// Where this node was written among its siblings - the builder path: which
    /// statement, which branch. Never crosses; the differ matches children by it.
    /// Design: docs/design/core/identity-and-diffing.md#keys
    var key: String?

    /// The element's properties, stored inline for up to 4 entries (zero heap allocation).
    var props: InlinePropMap

    /// Nested nodes: the slot children modifiers append. A container's own content
    /// waits in its producer until the differ describes the element.
    public var children: [Node]

    /// The container's content, run when the differ describes this element; nil once
    /// run.
    /// Design: docs/design/core/identity-and-diffing.md#containers-run-their-own-content
    var producer: (() -> [Node])?

    /// Set on a placeholder for a composed view whose body is not built yet
    /// (Stateful.swift). Stored inline (8-byte ref) so composed views allocate no RareStorage.
    var stateful: Stateful?

    /// Cold per-node modifiers; nil on the vast majority of nodes.
    var rare: RareStorage?

    private var flags: UInt8 = 0
    private var _fragmentContentIndex: Int8 = -1

    @inline(__always)
    private mutating func ensureRare() -> RareStorage {
        if rare == nil {
            let storage = RareStorage()
            rare = storage
            return storage
        }
        if !isKnownUniquelyReferenced(&rare) {
            rare = rare!.copy()
        }
        return rare!
    }

    var hasExplicitFontBasis: Bool {
        get { (flags & Flag.explicitFontBasis) != 0 }
        set { if newValue { flags |= Flag.explicitFontBasis } else { flags &= ~Flag.explicitFontBasis } }
    }

    /// A fixed frame owns view modifiers while its content keeps control members.
    var isFrameWrapper: Bool {
        get { (flags & Flag.frameWrapper) != 0 }
        set { if newValue { flags |= Flag.frameWrapper } else { flags &= ~Flag.frameWrapper } }
    }

    /// Child slot index of a distributing modifier wrapper (`0` for frame/clip/overlay,
    /// `1` for background, `nil` when the container does not distribute over fragments).
    var fragmentContentIndex: Int? {
        get { _fragmentContentIndex < 0 ? nil : Int(_fragmentContentIndex) }
        set { _fragmentContentIndex = newValue.map { Int8($0) } ?? -1 }
    }

    /// Single-slot containers wrap multi-child (or decorated) `.fragment` children in an implicit stack.
    var wrapsFragmentChildren: Bool {
        get { (flags & Flag.wrapsFragmentChildren) != 0 }
        set { if newValue { flags |= Flag.wrapsFragmentChildren } else { flags &= ~Flag.wrapsFragmentChildren } }
    }

    /// A composed container (such as a lazy stack or grid) that must keep its own element boundary
    /// when enclosing wrappers probe for `.fragment` children.
    var stopsFragmentDistribution: Bool {
        get { (flags & Flag.stopsFragmentDistribution) != 0 }
        set { if newValue { flags |= Flag.stopsFragmentDistribution } else { flags &= ~Flag.stopsFragmentDistribution } }
    }

    var strokeUsesForeground: Bool {
        get { (flags & Flag.strokeUsesForeground) != 0 }
        set { if newValue { flags |= Flag.strokeUsesForeground } else { flags &= ~Flag.strokeUsesForeground } }
    }

    var strokeBorderUsesForeground: Bool {
        get { (flags & Flag.strokeBorderUsesForeground) != 0 }
        set { if newValue { flags |= Flag.strokeBorderUsesForeground } else { flags &= ~Flag.strokeBorderUsesForeground } }
    }

    /// Whether `id` was synthesized by `ForEach` rather than explicitly written with `.id(...)`.
    var isForEachIdentity: Bool {
        get { (flags & Flag.forEachIdentity) != 0 }
        set { if newValue { flags |= Flag.forEachIdentity } else { flags &= ~Flag.forEachIdentity } }
    }

    var lazyIdentity: String? {
        get { rare?.lazyIdentity }
        set { if newValue != nil || rare != nil { ensureRare().lazyIdentity = newValue } }
    }

    var lazyGridSectionLayout: LazyVGridSectionLayout? {
        get { rare?.lazyGridSectionLayout }
        set { if newValue != nil || rare != nil { ensureRare().lazyGridSectionLayout = newValue } }
    }

    var buildLazyGridSection: ((LazyVGridSectionLayout) -> Node)? {
        get { rare?.buildLazyGridSection }
        set { if newValue != nil || rare != nil { ensureRare().buildLazyGridSection = newValue } }
    }

    var aim: AimBox? {
        get { rare?.aim }
        set { if newValue != nil || rare != nil { ensureRare().aim = newValue } }
    }

    var environments: [(key: ObjectIdentifier, object: AnyObject)] {
        get { rare?.environments ?? [] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().environments = newValue } }
        _modify { yield &ensureRare().environments }
    }

    var environmentValues: EnvironmentValues {
        get { rare?.environmentValues ?? EnvironmentValues() }
        set { if !newValue.isEmpty || rare != nil { ensureRare().environmentValues = newValue } }
        _modify { yield &ensureRare().environmentValues }
    }

    var focusedValues: FocusedValues {
        get { rare?.focusedValues ?? FocusedValues() }
        set { if !newValue.isEmpty || rare != nil { ensureRare().focusedValues = newValue } }
        _modify { yield &ensureRare().focusedValues }
    }

    var sceneFocusedValues: FocusedValues {
        get { rare?.sceneFocusedValues ?? FocusedValues() }
        set { if !newValue.isEmpty || rare != nil { ensureRare().sceneFocusedValues = newValue } }
        _modify { yield &ensureRare().sceneFocusedValues }
    }

    var session: ElementSession? {
        get { rare?.session }
        set { if newValue != nil || rare != nil { ensureRare().session = newValue } }
    }

    var inheritedMembers: [Prop: InheritedMember] {
        get { rare?.inheritedMembers ?? [:] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().inheritedMembers = newValue } }
        _modify { yield &ensureRare().inheritedMembers }
    }

    var distributedClone: (() -> Node)? {
        get { rare?.distributedClone }
        set { if newValue != nil || rare != nil { ensureRare().distributedClone = newValue } }
    }

    @MainActor mutating func setDistributedClone(_ make: @escaping () -> Node) {
        distributedClone = make
    }

    func clonedForDistributedSibling() -> Node {
        if let distributedClone {
            let fresh = distributedClone()
            let freshStateful = fresh.stateful
            let freshClone = fresh.distributedClone
            let freshAnchorBoxes = fresh.anchorBoxes
            let freshSeeds = fresh.preferenceSeeds
            let freshEvents = fresh.events
            let freshSyncEvents = fresh.syncEvents
            var merged = self
            merged.stateful = freshStateful
            merged.distributedClone = freshClone
            if !freshAnchorBoxes.isEmpty {
                merged.anchorBoxes = freshAnchorBoxes
                merged.preferenceSeeds = freshSeeds
                merged.events = freshEvents
                merged.syncEvents = freshSyncEvents
            }
            return merged
        }
        var copy = self
        if let producer {
            copy.producer = { producer().map { $0.clonedForDistributedSibling() } }
        }
        if !children.isEmpty {
            copy.children = children.map { $0.clonedForDistributedSibling() }
        }
        return copy
    }

    var lazyContent: LazyContent? {
        get { rare?.lazyContent }
        set { if newValue != nil || rare != nil { ensureRare().lazyContent = newValue } }
    }

    var lazyWindow: ObjectIdentifier? {
        get { rare?.lazyWindow }
        set { if newValue != nil || rare != nil { ensureRare().lazyWindow = newValue } }
    }

    var lazyRequestWindow: ObjectIdentifier? {
        get { rare?.lazyRequestWindow }
        set { if newValue != nil || rare != nil { ensureRare().lazyRequestWindow = newValue } }
    }

    var lazyRequestGenerationValue: (() -> Int)? {
        get { rare?.lazyRequestGenerationValue }
        set { if newValue != nil || rare != nil { ensureRare().lazyRequestGenerationValue = newValue } }
    }

    var lazyProducer: (([String: String]) -> [Node])? {
        get { rare?.lazyProducer }
        set { if newValue != nil || rare != nil { ensureRare().lazyProducer = newValue } }
    }

    var lazyRowReadings: LazyRowReadings? {
        get { rare?.lazyRowReadings }
        set { if newValue != nil || rare != nil { ensureRare().lazyRowReadings = newValue } }
    }

    var lazyRows: HostLazySource? {
        get { rare?.lazyRows }
        set { if newValue != nil || rare != nil { ensureRare().lazyRows = newValue } }
    }

    var lazyRequestGeneration: Int? {
        get { rare?.lazyRequestGeneration }
        set { if newValue != nil || rare != nil { ensureRare().lazyRequestGeneration = newValue } }
    }

    /// Runs the producer, if pending, filing its nodes ahead of the slots. Idempotent.
    mutating func materialize(reusing rows: [String: String] = [:]) {
        if let rare {
            if rare.lazyContent != nil {
                ensureRare().lazyContent = nil
            }
            if let make = rare.lazyProducer {
                ensureRare().lazyProducer = nil
                producer = nil
                children = make(rows) + children
            } else if let make = producer {
                producer = nil
                children = make() + children
            }
            let members = rare.inheritedMembers
            if !members.isEmpty {
                for (property, member) in members {
                    for index in children.indices {
                        children[index].inherit(property, member: member)
                    }
                }
            }
        } else if let make = producer {
            producer = nil
            children = make() + children
        }
    }

    var events: [Event: EventHandler] {
        get { rare?.events ?? [:] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().events = newValue } }
        _modify { yield &ensureRare().events }
    }

    var syncEvents: [Event: SyncEventHandler] {
        get { rare?.syncEvents ?? [:] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().syncEvents = newValue } }
        _modify { yield &ensureRare().syncEvents }
    }

    func sameEventKeys(as other: Node) -> Bool {
        func same<V>(_ a: [Event: V]?, _ b: [Event: V]?) -> Bool {
            let countA = a?.count ?? 0
            let countB = b?.count ?? 0
            if countA != countB { return false }
            if countA == 0 { return true }
            guard let a, let b else { return false }
            for key in a.keys where b[key] == nil { return false }
            return true
        }
        return same(rare?.events, other.rare?.events) && same(rare?.syncEvents, other.rare?.syncEvents)
    }

    /// Whether an external frame consumer requires the element's size to arrive.
    /// A GeometryReader instead consumes the current layout sample as input.
    var reportsFrame: Bool {
        guard let rare else { return false }
        return rare.events[.frameChanged] != nil || rare.syncEvents[.frameChanged] != nil
            || (props[.isGeometryReader]?.bool != true
                && (rare.events[.namedFramesChanged] != nil || rare.syncEvents[.namedFramesChanged] != nil
                    || rare.events[.safeAreaInsetsChanged] != nil || rare.syncEvents[.safeAreaInsetsChanged] != nil))
    }

    /// Whether this layout's children take their sizes at once: it or one of them is
    /// measured.
    var childSizesArrive: Bool {
        reportsFrame || children.contains(where: \.reportsFrame)
    }

    var animation: AnimationPlan? {
        get { rare?.animation }
        set { if newValue != nil || rare != nil { ensureRare().animation = newValue } }
    }

    var watches: [Watch] {
        get { rare?.watches ?? [] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().watches = newValue } }
        _modify { yield &ensureRare().watches }
    }

    var created: [EventHandler] {
        get { rare?.created ?? [] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().created = newValue } }
        _modify { yield &ensureRare().created }
    }

    var destroying: [EventHandler] {
        get { rare?.destroying ?? [] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().destroying = newValue } }
        _modify { yield &ensureRare().destroying }
    }

    var tasks: [TaskDeclaration] {
        get { rare?.tasks ?? [] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().tasks = newValue } }
        _modify { yield &ensureRare().tasks }
    }

    var destinations: [ObjectIdentifier: (Any) -> Node] {
        get { rare?.destinations ?? [:] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().destinations = newValue } }
        _modify { yield &ensureRare().destinations }
    }

    var itemDestination: ItemDestination? {
        get { rare?.itemDestination }
        set { if newValue != nil || rare != nil { ensureRare().itemDestination = newValue } }
    }

    var preferenceSeeds: [PreferenceSeed] {
        get { rare?.preferenceSeeds ?? [] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().preferenceSeeds = newValue } }
        _modify { yield &ensureRare().preferenceSeeds }
    }

    var anchorBoxes: [AnchorBox] {
        get { rare?.anchorBoxes ?? [] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().anchorBoxes = newValue } }
        _modify { yield &ensureRare().anchorBoxes }
    }

    var tapGestures: [(count: Int, explicit: Bool, handler: EventHandler)] {
        get { rare?.tapGestures ?? [] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().tapGestures = newValue } }
        _modify { yield &ensureRare().tapGestures }
    }

    var preferenceObservers: [PreferenceObserver] {
        get { rare?.preferenceObservers ?? [] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().preferenceObservers = newValue } }
        _modify { yield &ensureRare().preferenceObservers }
    }

    var preferenceTransforms: [PreferenceTransform] {
        get { rare?.preferenceTransforms ?? [] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().preferenceTransforms = newValue } }
        _modify { yield &ensureRare().preferenceTransforms }
    }

    var preferenceLayer: PreferenceLayerSpec? {
        get { rare?.preferenceLayer }
        set { if newValue != nil || rare != nil { ensureRare().preferenceLayer = newValue } }
    }

    var textRenderer: (any TextRenderer)? {
        get { rare?.textRenderer }
        set { if newValue != nil || rare != nil { ensureRare().textRenderer = newValue } }
    }

    var textLayoutBox: TextLayoutBox? {
        get { rare?.textLayoutBox }
        set { if newValue != nil || rare != nil { ensureRare().textLayoutBox = newValue } }
    }

    var customLayout: LayoutBox? {
        get { rare?.customLayout }
        set { if newValue != nil || rare != nil { ensureRare().customLayout = newValue } }
    }

    var canvas: CanvasBox? {
        get { rare?.canvas }
        set { if newValue != nil || rare != nil { ensureRare().canvas = newValue } }
    }

    var shapePath: ((Size) -> [Double])? {
        get { rare?.shapePath }
        set { if newValue != nil || rare != nil { ensureRare().shapePath = newValue } }
    }

    var layoutValues: [ObjectIdentifier: Any] {
        get { rare?.layoutValues ?? [:] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().layoutValues = newValue } }
        _modify { yield &ensureRare().layoutValues }
    }

    var keptState: [Stateful] {
        get { rare?.keptState ?? [] }
        set { if !newValue.isEmpty || rare != nil { ensureRare().keptState = newValue } }
        _modify { yield &ensureRare().keptState }
    }

    /// Adds a handler beside any the event already has, never instead of it.
    /// Design: docs/design/core/identity-and-diffing.md#handlers-and-their-ids
    mutating func addHandler(_ event: Event, _ handler: @escaping EventHandler) {
        let storage = ensureRare()
        if let priorSync = storage.syncEvents.removeValue(forKey: event) {
            storage.events[event] = {
                priorSync()
                try await handler()
            }
        } else if let existing = storage.events[event] {
            storage.events[event] = {
                try await existing()
                try await handler()
            }
        } else {
            storage.events[event] = handler
        }
    }

    /// Adds a synchronous non-throwing handler beside any the event already has.
    /// Stays on the zero-Task direct dispatch path unless an async handler is also attached.
    mutating func addSyncHandler(_ event: Event, _ handler: @escaping SyncEventHandler) {
        let storage = ensureRare()
        if let existingAsync = storage.events[event] {
            storage.events[event] = {
                try await existingAsync()
                handler()
            }
        } else if let existingSync = storage.syncEvents[event] {
            storage.syncEvents[event] = {
                existingSync()
                handler()
            }
        } else {
            storage.syncEvents[event] = handler
        }
    }

    /// A node of a type with its parts already made - what `Node(contract:)` and the
    /// library's structure are written over.
    init(
        type: NodeType,
        id: String? = nil,
        props: InlinePropMap = [:],
        children: [Node] = [],
        events: [Event: EventHandler] = [:]
    ) {
        self.type = type
        self.id = id
        self.props = props
        self.children = children
        if !events.isEmpty {
            let storage = RareStorage()
            storage.events = events
            self.rare = storage
        }
    }

    init(
        type: NodeType,
        id: String? = nil,
        props: [Prop: PropValue],
        children: [Node] = [],
        events: [Event: EventHandler] = [:]
    ) {
        self.init(type: type, id: id, props: InlinePropMap(props), children: children, events: events)
    }

    /// A node of an element's own type: how every element's view begins.
    ///
    ///     struct TrafficLight: View {
    ///         var node = Node(contract: TrafficLightContract.self)
    ///     }
    ///
    /// - Parameters:
    ///   - contract: the element's contract, which names its node type.
    ///   - id: who this element is, when the author says so. Nil leaves it to
    ///     be identified by where it was written.
    ///   - children: the nodes under it, in order. Empty for a leaf control.
    public init<Declaration: ElementContract>(
        contract: Declaration.Type,
        id: String? = nil,
        children: [Node] = []
    ) {
        self.init(type: Declaration.nodeType, id: id, children: children)
    }

    mutating func addTapGesture(count: Int?, _ handler: @escaping EventHandler) {
        tapGestures.append((max(1, count ?? 1), count != nil, handler))
        applyTapGestures()
    }

    mutating func mergeTapGestures(_ inherited: [(count: Int, explicit: Bool, handler: EventHandler)]) {
        tapGestures.append(contentsOf: inherited)
        applyTapGestures()
    }

    private mutating func applyTapGestures() {
        guard !tapGestures.isEmpty else { return }
        let entries = tapGestures
        let distinct = Set(entries.map(\.count))
        if distinct.count <= 1, let only = distinct.first {
            if only != 1 || entries.contains(where: \.explicit) || props[.tapCount] != nil {
                write(ViewContract.tapCount, only)
            }
        } else {
            write(ViewContract.tapCount, 1)
        }
        events[.tapGesture] = {
            let run = EventBuffer.tapRun ?? 1
            let target: Int?
            if distinct.count <= 1 {
                target = distinct.first
            } else if run <= 0 {
                target = distinct.min()
            } else if distinct.contains(run) {
                target = run
            } else {
                target = distinct.filter { run % $0 == 0 }.max()
            }
            guard let target else { return }
            for entry in entries where entry.count == target {
                try await entry.handler()
            }
        }
    }
}

/// Anything that describes itself as a UI tree. A view is a value; SwiftOmniUI reads
/// `node` whenever it needs the element's description.
@preconcurrency @MainActor public protocol Element {
    /// This view as a node, read afresh on every render.
    var node: Node { get }
}

extension Node {
    /// A lazy layout inserts the synthesized stack as one item. Only share
    /// effects that do not depend on each child's bounds or pivot.
    mutating func adoptLazyRowTransition() {
        guard props[.transition] == nil, let value = children.first?.props[.transition],
              children.dropFirst().allSatisfy({ $0.props[.transition] == value }),
              let transition = AnyTransition(propValue: value) else { return }
        for phase in [transition.insertion, transition.removal] {
            if phase.move != nil || phase.scaleX != nil || phase.scaleY != nil
                || phase.rotation != nil || phase.rotationX != nil || phase.rotationY != nil { return }
        }
        write(VisualElementContract.transition, transition)
    }
}

/// A `Node` is an `Element`, so raw nodes and controls mix in one builder.
extension Node: Element {
    /// Itself - a node already is what a view describes.
    public var node: Node { self }
}
