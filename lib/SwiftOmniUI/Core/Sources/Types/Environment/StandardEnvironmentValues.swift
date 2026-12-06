// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

/// `\.colorScheme` reads the appearance the host reports - light or dark, and
/// `system` where it has not said. Unwritten it answers live; a view that
/// reads it is rebuilt as the appearance moves.
struct ColorSchemeKey: EnvironmentKey {
    static var defaultValue: ColorScheme { StandardEnvironment.appInfo.colorScheme }
}

/// `\.accessibilityReduceMotion` reads whether the platform asks for less
/// motion - `false` where the platform has no such setting or has not said.
struct AccessibilityReduceMotionKey: EnvironmentKey {
    static let defaultValue = false
}

struct LayoutDirectionKey: EnvironmentKey {
    static var defaultValue: LayoutDirection { StandardEnvironment.locale.layoutDirection }
}

struct IsEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

struct ControlLabelsHiddenKey: EnvironmentKey {
    static let defaultValue = false
}

struct EstimatedItemHeightKey: EnvironmentKey {
    static let defaultValue: Double? = nil
}

extension EnvironmentValues {
    /// Whether a control should omit its separate caption from layout.
    var controlLabelsHidden: Bool {
        get { self[ControlLabelsHiddenKey.self] }
        set { self[ControlLabelsHiddenKey.self] = newValue }
    }

    /// Whether controls in this branch allow user interaction.
    public var isEnabled: Bool {
        get { self[IsEnabledKey.self] }
        set { self[IsEnabledKey.self] = newValue }
    }

    /// The color scheme the host reports.
    public var colorScheme: ColorScheme {
        get { self[ColorSchemeKey.self] }
        set { self[ColorSchemeKey.self] = newValue }
    }

    /// Layout direction reported by the host, or set by the enclosing branch.
    public var layoutDirection: LayoutDirection {
        get { self[LayoutDirectionKey.self] }
        set { self[LayoutDirectionKey.self] = newValue }
    }

    /// Whether the platform asks for less motion.
    public var accessibilityReduceMotion: Bool {
        get { self[AccessibilityReduceMotionKey.self] }
        set { self[AccessibilityReduceMotionKey.self] = newValue }
    }

    /// Advisory height in points used by lazy vertical stacks for unmeasured rows.
    public var estimatedItemHeight: Double? {
        get { self[EstimatedItemHeightKey.self] }
        set { self[EstimatedItemHeightKey.self] = newValue }
    }
}
