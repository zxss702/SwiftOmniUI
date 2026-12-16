//
//  ActivityIndicator.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/16.
//

/// The spinner shown while something is happening that has no measurable
/// length.
///
///     @State private var loading = false
///     …
///     ActivityIndicator(loading)
///         .tint(.firebrick)
///
/// For work whose progress can be measured, use a `ProgressBar`: a spinner
/// says "wait", a bar says "how much longer".
package struct ActivityIndicator: VisualElement, TintElement{
    /// The node this control describes.
    public var node: Node

    /// An empty one - what a `Style<ActivityIndicator>` is written against.
    package init() {
        node = Node(contract: ActivityIndicatorContract.self)
    }

    /// A spinner, spinning or still - and still is invisible on most
    /// platforms, so `ActivityIndicator(loading)` shows only while work runs.
    package init(_ isRunning: Bool) {
        node = Node(contract: ActivityIndicatorContract.self)
        node.write(ActivityIndicatorContract.isRunning, isRunning)
    }
}

extension ActivityIndicator {
    /// How the control draws - `.circular` keeps the wheel; `.linear` asks the
    /// host's bar, which every platform may or may not have:
    ///
    ///     ActivityIndicator(loading)
    ///         .progressViewStyle(.circular)
    public func progressViewStyle(_ style: some ProgressViewStyle) -> Modified {
        setValue(ActivityIndicatorContract.progressStyle, style.progressStyleToken)
    }
}
