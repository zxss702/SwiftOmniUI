// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// Styles: what every control of a type looks like, resolved on this side
// before the patch. A style is written with a control's own modifiers and
// carries only its target's property half.
// Design: docs/design/views/styles.md#styles-are-resolved-before-the-patch

/// Property values for every control of a type.
///
///     Style<Button>()
///         .foregroundStyle(.white)
///         .background(AppColors.primary)
///         .shape(.roundedRectangle(8))
///         .contentPadding(14, 10)
///         .visualState(.disabled) { $0
///             .foregroundStyle(AppColors.gray950)
///             .background(AppColors.gray200)
///         }
///
/// A style takes the modifiers of its target's properties and nothing else:
/// an event, a gesture, an `.id()` or another control's property does not
/// compile. Write it as `Style<Button>`; `Context` keeps a visual state from
/// holding another.
public struct StyleBag<Target: StyleTarget, Context> {
    /// The setters written so far, on a node of the target's type.
    public var node: Node

    /// The key a keyed style is asked for by; nil for one every control of
    /// the type gets.
    var key: String?

    /// The key of the style this one starts from, flattened away when the
    /// sheet is built.
    var basedOn: String?

    /// The states written so far, in writing order.
    var states: [DeclaredState] = []

    @MainActor init(key: String?) {
        node = Node(type: Target.styleNodeType)
        self.key = key
    }
}

/// The context of the style itself, where `visualState` and `basedOn` may be
/// written. See `StyleBag`.
public enum StyleBase {}

/// The context inside a `visualState` closure: the same property surface,
/// minus what only the style itself can carry - a state cannot hold a state.
public enum StyleState {}

/// A style, `Style<Button>()`: a `StyleBag` with its context filled in.
public typealias Style<Target: StyleTarget> = StyleBag<Target, StyleBase>

extension StyleBag: PropertyContainer {
    /// A style's modifiers give back the style, so the chain goes on offering
    /// what the target can carry.
    public typealias Modified = StyleBag<Target, Context>
}

extension StyleBag where Context == StyleBase {
    /// A style every control of the type gets.
    @MainActor public init() {
        self.init(key: nil)
    }

    /// A style asked for by name - `.style("Headline")` on a control.
    @MainActor public init(_ key: String) {
        self.init(key: key)
    }

}

extension StyleBag where Context == StyleBase {
    /// The style with its target forgotten, for a `StyleSheet`: the target's
    /// node type, its values and its states.
    var erased: AnyStyle {
        AnyStyle(
            target: node.type,
            key: key,
            basedOn: basedOn,
            props: node.props,
            states: states)
    }
}

/// A style whose target type has been forgotten - what a `StyleSheet`
/// collects, made from a `Style<Text>()` and never by hand.
public struct AnyStyle {
    /// The node type this style is for - the target's own.
    let target: NodeType

    /// The key it is asked for by, or nil for the one every control of the type
    /// gets.
    let key: String?

    /// The style it starts from, until the sheet flattens the chain.
    let basedOn: String?

    /// What it sets.
    var props: [Prop: PropValue]

    /// The states it declares, in writing order.
    var states: [DeclaredState]
}
