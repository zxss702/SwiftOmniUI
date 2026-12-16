//
//  WindowBuilder.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

/// Builds the one window a scene's `main:` or a group's closure answers - an
/// `if` choosing between two being the one thing it adds to a plain return.
@resultBuilder
public enum WindowBuilder {
    /// A window written as a statement.
    public static func buildExpression(_ window: WindowScene) -> WindowScene { window }

    /// The one window the closure holds.
    public static func buildBlock(_ window: WindowScene) -> WindowScene { window }

    /// The `if` branch of an if/else.
    public static func buildEither(first window: WindowScene) -> WindowScene { window }

    /// The `else` branch.
    public static func buildEither(second window: WindowScene) -> WindowScene { window }

    /// What an `if #available(…)` block builds.
    public static func buildLimitedAvailability(_ window: WindowScene) -> WindowScene { window }
}
