//
//  Lock.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

import Synchronization

/// The lock state several threads touch stands behind, the state beside it.
/// Design: docs/design/core/concurrency.md#the-lock
struct Lock: ~Copyable, Sendable {
    private let mutex = Mutex(())

    /// Runs `body` holding the lock; not reentrant, so what it takes out runs after.
    borrowing func withLock<Result>(_ body: () -> Result) -> Result {
        mutex.withLock { _ in body() }
    }
}
