// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

#if canImport(SwiftUI)
import SwiftUI

private struct EstimatedItemHeightKey: EnvironmentKey {
    static let defaultValue: Double? = nil
}

extension EnvironmentValues {
    /// Advisory height in points used by lazy vertical stacks for unmeasured rows.
    public var estimatedItemHeight: Double? {
        get { self[EstimatedItemHeightKey.self] }
        set { self[EstimatedItemHeightKey.self] = newValue }
    }
}
#endif
