//
//  StateStorage.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// Where a state's value lives, one level below the `@State` property wrapper.
// Design: docs/design/core/state.md#storage-and-box

import Foundation

/// State's modify accessor lends its stored value across a caller's mutation.
/// It needs an explicit lock lifetime rather than a closure-scoped Mutex hold.
private final class StateStorageLock: @unchecked Sendable {
    private let raw = NSLock()

    func lock() { raw.lock() }
    func unlock() { raw.unlock() }

    func withLock<Result>(_ body: () -> Result) -> Result {
        lock()
        defer { unlock() }
        return body()
    }
}

extension State {
    /// Where the value lives, one level below the box: a fresh box adopts its
    /// predecessor's storage, so every box that stood for this state shares it and
    /// its lock. Internal, so the tests can hold its invariants.
    /// Design: docs/design/core/state.md#storage-and-box
    final class Storage: @unchecked Sendable, NamedState {
        private let guarded = StateStorageLock()

        /// The value, once anybody has wanted it; one optional deeper than `Value`, so a
        /// nil value is told from no value yet.
        private var held: Value?

        /// What the value would be, until something asks.
        /// Design: docs/design/core/state.md#the-initial-value-waits
        private var make: (() -> Value)?

        /// What the author calls this state (Builds.swift). Outside the
        /// lock: every walk writes the same name.
        nonisolated(unsafe) var origin: String?

        /// Names this storage where nothing has yet - under the lock, since two first
        /// touches of a model may race.
        func name(once name: String) {
            guarded.withLock {
                if origin == nil { origin = name }
            }
        }

        /// Whether any build ever read this state - sticky, and what a write consults
        /// before asking for a render.
        /// Design: docs/design/core/invalidation.md#live-readers
        nonisolated(unsafe) var readAtBuild = false

        /// What every write ends with: the readers are asked, and nobody where no
        /// build read the state.
        func askForRender() {
            if readAtBuild {
                Renderer.shared.stateChanged(self)
            }
        }

        init(_ make: @escaping () -> Value) {
            self.make = make
        }

        /// The value, worked out the first time; called under the lock only.
        private func settled() -> Value {
            if let make {
                held = make()
                self.make = nil
            }

            // Written just above where it was missing.
            return held!
        }

        /// The value, read or written whole under the lock.
        var value: Value {
            get {
                guarded.withLock { settled() }
            }
            set {
                guarded.withLock {
                    held = newValue
                    make = nil
                }
            }
        }

        /// Borrow the stored value for a read-modify-write expression such as
        /// `rows[index] = row`. Returning a copied Array from `value` would
        /// trigger a full buffer copy at every element write in a folder diff.
        var mutableValue: Value {
            get { value }
            _modify {
                guarded.lock()
                _ = settled()
                defer {
                    keep?(held!)
                    guarded.unlock()
                }
                yield &held!
            }
        }

        /// What a kept state does with every value it takes: marking its key for saving.
        /// Set once, as the state claims its key.
        /// Design: docs/design/core/state.md#kept-state
        nonisolated(unsafe) var keep: ((Value) -> Void)?

        /// Samples external preferences writes before a kept state is read.
        nonisolated(unsafe) var refreshPersistent: (() -> Void)?

        /// Writes the value and keeps it under one hold, so a kept state's save never
        /// comes apart from its write. `keep` runs under the lock.
        /// Design: docs/design/core/state.md#writes-from-any-thread
        func write(_ newValue: Value) {
            guarded.withLock {
                held = newValue
                make = nil
                keep?(newValue)
            }
        }

        /// Reads, changes, writes and records under one hold, so two tasks counting at
        /// once both count.
        func update(_ transform: (Value) -> Value) {
            guarded.withLock {
                let settled = transform(settled())

                held = settled
                make = nil
                keep?(settled)
            }
        }
    }
}
