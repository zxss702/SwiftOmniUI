//
//  Lifetime.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/12.
//  Update by 知阳 on 2026/10/30.
//

// `.onAppear` and `.onDisappear`: about the tree, not the platform. They run
// after the render's walk, and what they write is in its message.
// Design: docs/design/core/identity-and-diffing.md#created-and-destroying

extension View {
    /// Runs something once, when the view is first described - its `@State`
    /// adopted and its `@Environment` resolved. This library's own.
    ///
    ///     VStack { … }
    ///         .onAppear { window.title = "Gallery" }
    ///
    /// Once per element, the outermost first; an element that leaves the tree and
    /// comes back is a new one. What it writes before its first suspension is sent
    /// in the render that brings the element, so a window arrives with the title
    /// and size written here.
    ///
    /// - Parameter handler: what to run.
    public func onAppear(_ handler: @escaping EventHandler) -> ModifiedContent {
        revised { $0.created.append(handler) }
    }

    /// Runs something once, as the view leaves the tree, while its `@State` and
    /// `@Environment` still answer. This library's own.
    ///
    ///     TextEditor(text)
    ///         .onDisappear { try await save(text) }
    ///
    /// Everything under a leaving element goes with it, innermost first, before
    /// anything arriving in its place is created - so what it saves is there for
    /// that one to read.
    ///
    /// - Parameter handler: what to run.
    public func onDisappear(_ handler: @escaping EventHandler) -> ModifiedContent {
        revised { $0.destroying.append(handler) }
    }
}
