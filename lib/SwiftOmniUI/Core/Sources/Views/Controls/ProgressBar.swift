//
//  ProgressBar.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/16.
//

/// How far along something is, from 0 to 1.
///
///     @State private var done = 0.0
///
///     ProgressBar(done)
///         .tint(.firebrick)
///
/// A fraction, not a percentage and not a count: 0.4 is four tenths of the
/// way through, so a job counting files divides by the total itself. For work with no measurable length, use an
/// `ActivityIndicator`.
///
/// `.progress($done)` carries it from a state, animated to each new value.
package struct ProgressBar: VisualElement, TintElement{
    /// The node this control describes.
    public var node: Node

    /// An empty one - what a `Style<ProgressBar>` is written against.
    package init() {
        node = Node(contract: ProgressBarContract.self)
    }

    /// A bar filled `progress` of the way, from 0 to 1. The host clamps
    /// anything outside that.
    package init(_ progress: Double) {
        node = Node(contract: ProgressBarContract.self)
        node.write(ProgressBarContract.progress, progress)
    }
}

extension ProgressBar {
    /// How the control draws - `.linear` keeps the bar; `.circular` asks the
    /// host's wheel, which every platform may or may not have:
    ///
    ///     ProgressBar(done)
    ///         .progressViewStyle(.linear)
    public func progressViewStyle(_ style: some ProgressViewStyle) -> Modified {
        setValue(ProgressBarContract.progressStyle, style.progressStyleToken)
    }
}
