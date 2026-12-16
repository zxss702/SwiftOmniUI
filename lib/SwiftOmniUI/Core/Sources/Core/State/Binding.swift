//
//  Binding.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// `Binding`: a state borrowed from whoever owns it. A write through it reaches
// the owner and asks the owner's readers for a render.
// Design: docs/design/core/state.md#bindings

/// A piece of state a view borrows from whoever owns it.
///
///     struct ResetRow: View {
///         @Binding var counter: Int
///
///         var content: any View {
///             Button("Reset").onClicked { counter = 0 }
///         }
///     }
///
///     ResetRow(counter: $counter)
///
/// A write through it reaches the owner. `$` lends everything the owner can do:
/// a borrower may write the whole value or one property of it, and a model lent
/// this way may be edited or replaced; to hand over less, hand over the value or
/// the object instead. A class of `@State` properties is lent the same way:
/// `@Binding var basket: Basket`, with `basket.$note` the note's own state.
@propertyWrapper
@dynamicMemberLookup
public struct Binding<Value> {
    // Two closures: reading and writing is all a binding asks of what it borrows.
    private let read: () -> Value
    private let write: (Value) -> Void

    // Who this borrows from - the storage and which part of it - so two spellings
    // of one state recognize each other. Only `described` reads it.
    // Design: docs/design/core/state.md#bindings
    let lender: AnyObject?
    let lent: AnyHashable?
    private let overridesTransaction: Bool

    /// A binding to state somebody else owns. `$counter` is the ordinary way to
    /// get one.
    public init(_ state: State<Value>) {
        read = { state.get() }
        write = { state.wrappedValue = $0 }
        lender = state.lender
        lent = nil
        overridesTransaction = false
    }

    /// A binding over a storage no box holds.
    init(over storage: State<Value>.Storage) {
        read = {
            if Renderer.shared.stateRead(storage) { storage.readAtBuild = true }

            return storage.value
        }
        write = {
            storage.write($0)
            storage.askForRender()
        }
        lender = storage
        lent = nil
        overridesTransaction = false
    }

    /// The one the property subscripts use, with who the value came from.
    init(
        read: @escaping () -> Value,
        write: @escaping (Value) -> Void,
        lender: AnyObject?,
        lent: AnyHashable?,
        overridesTransaction: Bool = false
    ) {
        self.read = read
        self.write = write
        self.lender = lender
        self.lent = lent
        self.overridesTransaction = overridesTransaction
    }

    /// A binding to something this library does not own: read it with `get`, write
    /// it with `set`.
    ///
    ///     TextField(Binding(get: { settings.name }, set: { settings.name = $0 }))
    ///
    /// Whether a write asks for a render is the setter's business: writing a
    /// `@State` does.
    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {
        read = get
        write = set
        lender = nil
        lent = nil
        overridesTransaction = false
    }

    /// The value this borrows. Writing goes straight to the owner, and asks
    /// the owner's readers for a render as any other write does.
    public var wrappedValue: Value {
        get { read() }

        // Nonmutating: what changes is what the owner holds.
        nonmutating set { write(newValue) }
    }

    /// So a borrowed value can be lent on again, unchanged.
    public var projectedValue: Binding<Value> { self }

    /// A binding handed on as it is - which is what lets a closure handed one
    /// name its parameter `$id`, and read the value as `id`:
    ///
    ///     WindowGroup(.document, for: UUID.self) { $id in DocumentWindow(id: id) }
    ///
    /// - Parameter projectedValue: the binding.
    public init(projectedValue: Binding<Value>) {
        self = projectedValue
    }

    /// A binding to one property of what this borrows - `$profile.name`.
    ///
    ///     TextField($profile.name)
    ///
    /// For a value: the whole is read, the property written, and the whole put back.
    /// A model takes the subscript below.
    public subscript<Subject>(
        dynamicMember keyPath: WritableKeyPath<Value, Subject>
    ) -> Binding<Subject> {
        Binding<Subject>(
            read: { wrappedValue[keyPath: keyPath] },
            write: { newValue in
                var whole = wrappedValue
                whole[keyPath: keyPath] = newValue
                wrappedValue = whole
            },
            lender: lender,
            lent: keyPath)
    }

    /// A binding to one property of a model, through the model - `$basket.note`.
    ///
    ///     TextField($basket.note)
    ///
    /// The write goes straight to the object, and nothing is put back. It is a part
    /// of the state holding the model; the property's own state is `basket.$note`,
    /// which is what a control the host carries is handed.
    public subscript<Subject>(
        dynamicMember keyPath: ReferenceWritableKeyPath<Value, Subject>
    ) -> Binding<Subject> {
        Binding<Subject>(
            read: { wrappedValue[keyPath: keyPath] },
            write: { wrappedValue[keyPath: keyPath] = $0 },
            lender: lender,
            lent: keyPath)
    }
}

extension Binding where Value: MutableCollection, Value.Index: Hashable {
    /// A binding to one element of what this borrows - `$hops[2]`.
    ///
    ///     ForEach(Array(hops.enumerated()), id: \.offset) { hop in
    ///         Stepper($hops[hop.offset])
    ///     }
    ///
    /// The whole is read, the element written, and the whole put back. It is a part
    /// of the state, which a driven modifier refuses: values the host animates
    /// separately are separate states.
    ///
    /// - Parameter index: which element, in the collection's own index space.
    public subscript(index: Value.Index) -> Binding<Value.Element> {
        Binding<Value.Element>(
            read: { wrappedValue[index] },
            write: { newValue in
                var whole = wrappedValue
                whole[index] = newValue
                wrappedValue = whole
            },
            lender: lender,
            lent: index)
    }
}

extension Binding {
    /// The storage this binding borrows, where it is a whole `@State`'s; nothing for
    /// a part of a state or a binding made from closures.
    var described: State<Value>.Storage? {
        !overridesTransaction && lent == nil ? lender as? State<Value>.Storage : nil
    }

    /// The value as it stands, without recording a read - what the machinery of a
    /// write reads.
    /// Design: docs/design/core/state.md#reading-without-recording
    var standing: Value { described.map { $0.value } ?? wrappedValue }
}

// MARK: - A write that lands

extension Binding {
    /// Writes a report - a value the platform measured or the user moved - without
    /// saving it as a persisted edit.
    func land(_ value: Value) {
        if let storage = described {
            storage.value = value
            storage.askForRender()
        } else {
            wrappedValue = value
        }
    }
}

extension Binding: BorrowedState {
    var lends: (lender: AnyObject?, lent: AnyHashable?) { (lender, lent) }
}

/// `@unchecked Sendable` for the reason `State` is: a handler's `async let` child
/// writes through a binding from the pool.
/// Design: docs/design/core/state.md#sendable-promises
extension Binding: @unchecked Sendable {}

extension Binding {
    /// A copy of this binding whose writes run under `transaction`.
    ///
    ///     Toggle(isOn: $showDetails.transaction(.init(animation: .snappy)))
    public func transaction(_ transaction: Transaction) -> Binding<Value> {
        Binding(
            read: read,
            write: { value in withTransaction(transaction) { write(value) } },
            lender: lender,
            lent: lent,
            overridesTransaction: true)
    }

    /// A copy of this binding whose writes animate under `animation`.
    ///
    ///     Toggle(isOn: $showDetails.animation(.snappy))
    public func animation(_ animation: Animation? = .default) -> Binding<Value> {
        var transaction = Transaction()
        transaction.animation = animation
        return self.transaction(transaction)
    }
}
