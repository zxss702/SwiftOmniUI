//
//  PageElement+Foundation.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/8.
//

// `navigationDocument(_:)` taking a `URL` - SwiftUI's spelling, where the
// core modifier only knows a document path as text.

import Foundation
import SwiftOmniUICore

extension View {
    /// The document the page stands for, as a file `URL` - SwiftUI's
    /// `.navigationDocument(url)`. Its path is what crosses to the host.
    ///
    ///     EditorView()
    ///         .navigationDocument(documentURL)
    public func navigationDocument(_ url: URL) -> ModifiedContent {
        navigationDocument(url.path)
    }
}
