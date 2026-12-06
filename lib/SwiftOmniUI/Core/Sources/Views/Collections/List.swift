// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

/// Items shown by the platform's own collection - as many as you like, since
/// only the ones the platform holds on screen are built.
///
///     @State private var chosen: String?
///
///     List(files, id: \.path) { file in
///         Text(file.name).contentPadding(14, 10)
///     }
///     .selection($chosen)
///     .onItemActivated { path in open(path) }
///
/// Each item is built when the platform first shows it, as a view of its own:
/// a state it reads builds that item alone, and a state it declares lives
/// while the platform holds it. The platform scrolls, reuses its cells, lets
/// the user choose and open items, and tells assistive technology about them.
///
/// An item names itself by `String(describing:)` of its identity, so two items
/// must describe differently.
public struct List<Items: RandomAccessCollection, Id: Hashable>: View {
    /// The items, their identities and their views - one source a build.
    private let source: ItemsSource<Items, Id>

    /// The identities the host holds in its cells, as it last said.
    @State private var realized: [String] = []

    private var layout = ItemsLayout.list()
    private var headerView: (any View)?
    private var footerView: (any View)?
    private var empty: (any View)?
    private var choice: Choice?
    private var activated: ValueEventHandler<Id>?
    private var endReached: (within: Int, handler: EventHandler)?
    private var aimed: Aim<ListContract>?

    /// A list of `items`, each its own identity, each looking as `content` says.
    public init(_ items: Items, @ViewBuilder content: @escaping (Items.Element) -> any View)
    where Items.Element: Hashable, Id == Items.Element {
        source = ItemsSource(groups: [ItemsGroup(items, content: content)], grouped: false)
    }

    /// A list of `items`, each named by the property `id`, each looking as
    /// `content` says.
    public init(_ items: Items, id: KeyPath<Items.Element, Id>, @ViewBuilder content: @escaping (Items.Element) -> any View) {
        source = ItemsSource(groups: [ItemsGroup(items, id: id, content: content)], grouped: false)
    }

    /// A list of groups, each under its header and over its footer.
    @_spi(Host) public init(groups: [ItemsGroup<Items, Id>]) {
        source = ItemsSource(groups: groups, grouped: true)
    }

    /// The platform's collection - or, while there are no items, the empty
    /// view in its place.
        public var body: some View { AnyView(content) }

        private var content: any View {
        source.finish(header: headerView, footer: footerView)
        if source.entries.isEmpty, let empty {
            return empty.frame(maxWidth: .infinity, maxHeight: .infinity)
        }

        let source = self.source
        let realized = self.realized
        let held = $realized
        var element = ListElement()
        element.node.write(ListContract.items, source.entries)
        element.node.write(ListContract.itemsLayout, layout)
        element.node.producer = { source.children(realized: realized) }
        element.node.aim = aimed?.box

        element.node.addHandler(ListContract.realizedChanged.token) {
            guard let identities = MemberValues.carried(
                EventBuffer.current, by: ListContract.realizedChanged.name, as: [String].self),
                identities != held.wrappedValue
            else { return }

            held.wrappedValue = identities
        }

        if let choice {
            element.node.write(ListContract.selectionMode, choice.mode)
            element.node.write(ListContract.selectedItems, source.identities(of: choice.chosen))
            element.node.addHandler(ListContract.selectionChanged.token) {
                guard let identities = MemberValues.carried(
                    EventBuffer.current, by: ListContract.selectionChanged.name, as: [String].self)
                else { return }

                var seen = Set<Id>(minimumCapacity: identities.count)
                var ids: [Id] = []
                ids.reserveCapacity(identities.count)
                for identity in identities {
                    if let id = source.id(for: identity), seen.insert(id).inserted {
                        ids.append(id)
                    }
                }
                choice.write(ids)
            }
        }

        if let activated {
            element.node.addHandler(ListContract.itemActivated.token) {
                guard let identity = MemberValues.carried(
                    EventBuffer.current, by: ListContract.itemActivated.name, as: String.self),
                    let id = source.id(for: identity)
                else { return }

                try await activated(id)
            }
        }

        if let endReached {
            element.node.write(ListContract.endReachedWithin, endReached.within)
            element.node.addHandler(ListContract.endReached.token, endReached.handler)
        }

        return element
    }
}

extension List {
    /// A selection binding, whatever its type: how many it allows, what it
    /// holds now, and how the user's choice is written back.
    struct Choice {
        let mode: SelectionMode
        let chosen: [Id]
        let write: ([Id]) -> Void
    }

    /// Down, across, or in columns; eight points between items by default.
    /// An explicit zero keeps adjacent items flush.
    ///
    ///     List(tags) { Tag($0) }.itemsLayout(.row(spacing: 8))
    @_spi(Host) public func itemsLayout(_ layout: ItemsLayout) -> Self {
        var copy = self
        copy.layout = layout
        return copy
    }

    /// One item chosen at a time, borrowed two-way: the user's choice is
    /// written here, nil where they let it go, and assigning it chooses.
    internal func selection(_ binding: Binding<Id?>) -> Self {
        var copy = self
        copy.choice = Choice(
            mode: .single,
            chosen: binding.wrappedValue.map { [$0] } ?? [],
            write: { ids in if ids.first != binding.wrappedValue { binding.wrappedValue = ids.first } })
        return copy
    }

    /// As many items chosen as the user likes, borrowed two-way.
    internal func selection(_ binding: Binding<Set<Id>>) -> Self {
        var copy = self
        copy.choice = Choice(
            mode: .multiple,
            chosen: Array(binding.wrappedValue),
            write: { ids in if Set(ids) != binding.wrappedValue { binding.wrappedValue = Set(ids) } })
        return copy
    }

    /// Hears the user open an item - a tap on a phone, a double-click or Return
    /// on a desktop - handed its identity.
    @_spi(Host) public func onItemActivated(_ handler: @escaping ValueEventHandler<Id>) -> Self {
        var copy = self
        copy.activated = handler
        return copy
    }

    /// Hears the user scroll within `within` items of the end - where more
    /// items are loaded. It may be heard again before the items arrive, so a
    /// handler that loads guards itself.
    @_spi(Host) public func onEndReached(within: Int = 0, _ handler: @escaping EventHandler) -> Self {
        var copy = self
        copy.endReached = (within: max(within, 0), handler: handler)
        return copy
    }

    /// A view standing before every item, scrolled with them.
    @_spi(Host) public func header(_ view: any View) -> Self {
        var copy = self
        copy.headerView = view
        return copy
    }

    /// A view standing after every item, scrolled with them.
    @_spi(Host) public func footer(_ view: any View) -> Self {
        var copy = self
        copy.footerView = view
        return copy
    }

    /// A view shown in the list's place while it has no items.
    @_spi(Host) public func emptyView(_ view: any View) -> Self {
        var copy = self
        copy.empty = view
        return copy
    }

    /// Aims `aim` at this list, for `scrollTo`.
    ///
    ///     @Aim(ListContract.self) private var list
    ///
    ///     List(rows) { Row($0) }.aim(list)
    ///     Button("Top").onClicked { try await list.scrollTo(rows[0], anchor: .start) }
    @_spi(Host) public func aim(_ aim: Aim<ListContract>) -> Self {
        var copy = self
        copy.aimed = aim
        return copy
    }
}

/// The platform's collection an List stands on.
struct ListElement: View {
    var node = Node(contract: ListContract.self)
}
