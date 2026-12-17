//
//  Invalidation.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/4.
//

// Which state was read where: the half of invalidation the differ cannot see.
// The other half, which state was written, is `Renderer.stateChanged`.
// Design: docs/design/core/invalidation.md#two-facts

import Observation
import Synchronization

/// The read scopes open now, innermost last: one around each build the differ
/// runs, and one around the root build.
/// Design: docs/design/core/invalidation.md#the-reader-is-the-closure-that-read
enum ReadScope {
    /// Thread currently running a UI build (0 when no scope is open).
    /// Background threads reading state observe `ownerThread != currentThread()`
    /// lock-free and never contend on or pollute the UI thread's read stack.
    private static let ownerThread = Atomic<UInt64>(0)

    /// Active read sets on the UI thread, innermost last.
    private nonisolated(unsafe) static var stack: [Set<ObjectIdentifier>] = []

    /// Recycled read sets on the UI thread to avoid per-container Set allocations.
    private nonisolated(unsafe) static var setPool: [Set<ObjectIdentifier>] = []

    /// Recycled unused observation tokens on the UI thread.
    private nonisolated(unsafe) static var tokenPool: [ObservationToken] = []

    /// Records a read into the innermost open scope, answering whether one was open.
    /// Lock-free: a single relaxed atomic load + thread ID check.
    /// Design: docs/design/core/invalidation.md#reads-from-other-threads
    @discardableResult
    static func note(_ id: ObjectIdentifier) -> Bool {
        let owner = ownerThread.load(ordering: .relaxed)
        guard owner != 0, owner == currentThread() else { return false }
        stack[stack.count - 1].insert(id)
        return true
    }

    @inline(__always)
    private static func pushScope() -> Bool {
        let isOuter = stack.isEmpty
        var set = setPool.popLast() ?? []
        if !set.isEmpty { set.removeAll(keepingCapacity: true) }
        stack.append(set)
        if isOuter {
            ownerThread.store(currentThread(), ordering: .relaxed)
        }
        return isOuter
    }

    @inline(__always)
    private static func popScope(isOuter: Bool) -> Set<ObjectIdentifier> {
        if isOuter {
            ownerThread.store(0, ordering: .relaxed)
        }
        return stack.removeLast()
    }

    /// Runs a build with a scope of its own open, and returns what it read.
    static func collect<T>(_ build: () -> T) -> (value: T, reads: Set<ObjectIdentifier>) {
        let isOuter = pushScope()
        let value = build()
        let reads = popScope(isOuter: isOuter)
        return (value, reads)
    }

    /// The same, accumulating into a set the caller keeps across nested placeholders.
    static func collect<T>(
        into reads: inout Set<ObjectIdentifier>,
        _ build: () -> T
    ) -> T {
        let isOuter = pushScope()
        let value = build()
        var found = popScope(isOuter: isOuter)
        if !found.isEmpty {
            if reads.isEmpty {
                reads = found
                return value
            }
            reads.formUnion(found)
            found.removeAll(keepingCapacity: true)
        }
        if setPool.count < 32 {
            setPool.append(found)
        }
        return value
    }

    /// `collect`, with an observation scope armed around the build: a build
    /// that reads an `@Observable` model's property leaves the token its reads
    /// keep, and the next write to a read property reports the token changed -
    /// the ordinary walk then rebuilds exactly what read it.
    /// Design: docs/design/core/state.md#an-observable-model
    static func observed<T>(_ build: () -> T) -> (value: T, reads: Set<ObjectIdentifier>) {
        var reads: Set<ObjectIdentifier> = []
        let value = observed(into: &reads, build)
        return (value, reads)
    }

    /// `collect(into:)`, under an observation scope.
    static func observed<T>(
        into reads: inout Set<ObjectIdentifier>,
        _ build: () -> T
    ) -> T {
        var token: ObservationToken? = tokenPool.popLast() ?? ObservationToken()

        let value = withObservationTracking {
            collect(into: &reads, build)
        } onChange: { [token] in
            token?.fire()
        }

        // `withObservationTracking` retains `onChange` only when `build` actually
        // read at least one `@Observable` property. If `token` is still uniquely
        // referenced (and `onChange` did not fire inline), no model was observed, so
        // we recycle the token and skip arming a dead entry in the renderer.
        if !isKnownUniquelyReferenced(&token) || token!.fired.load(ordering: .relaxed) {
            let armed = token!
            Renderer.shared.arm(armed)
            reads.insert(ObjectIdentifier(armed))
        } else if tokenPool.count < 64, let unused = token {
            tokenPool.append(unused)
        }
        return value
    }
}

/// What an element's reads keep for the `@Observable` models its last build
/// touched. `withObservationTracking` does not say which property moved, so a
/// write is reported as a change of this token: it stands in the reads like a
/// state's, and the changed set then rebuilds only the elements whose bodies
/// read the model.
final class ObservationToken: NamedState, @unchecked Sendable {
    let fired = Atomic<Bool>(false)
    private let disarmed = Atomic<Bool>(false)

    /// What an inspector calls a build a model write caused.
    var origin: String? { "an @Observable model" }

    func fire() {
        fired.store(true, ordering: .relaxed)
        guard !disarmed.load(ordering: .relaxed) else { return }
        Renderer.shared.stateChanged(self)
    }

    func disarm() {
        disarmed.store(true, ordering: .relaxed)
    }
}
