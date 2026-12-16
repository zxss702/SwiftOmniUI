//
//  ApplicationSession.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

/// The application as it runs: where it stands, what its controls look like,
/// how its values animate, what it keeps between launches, and opening another
/// of its scenes.
///
///     @Environment private var application: ApplicationSession
///
///     Button("New window").onClicked { try await application.openScene() }
///
/// A session is one opening of something declared: the application from its
/// start to the end of its process, a scene from its main window opening to
/// its closing, a window from `.created` to `.destroying`, a content page for
/// as long as its element lives. Each is in the environment of everything
/// under it - `ApplicationSession`, `SceneSession`, `WindowSession`,
/// `PageSession` - so a view acts on the one it is in, from a handler, an
/// engine or a task alike.
///
/// Design: docs/design/types/sessions.md#one-opening-of-something-declared
public final class ApplicationSession {
    /// Where the application stands: in front, behind another application, or
    /// out of sight, as the host maps its native application and window
    /// lifecycle.
    @State public internal(set) var phase: ApplicationPhase = .active

    /// The sessions of the scenes open right now, in the order they opened -
    /// read like any state, so a view that shows them is built again as a
    /// scene opens or closes.
    ///
    ///     Text("\(application.scenes.count) open")
    public var scenes: [SceneSession] { Scenes.shared.list.map(\.session) }

    /// How changes without an explicit animation behave throughout the application.
    ///
    ///     application.animation = .spring(response: 0.26)
    ///
    /// A colour animates to its new colour, a view that grew to its new size.
    /// The default is `.none`, so ordinary state assignments draw immediately.
    /// A view overrides it with `.animation(_:)`, a state with
    /// `@State(animation:)`, and one write with `$state.journey.snap(to:)` or
    /// `$state.journey.move(to:_:)`.
    @State public var animation: Animation = .none

    /// Every key the application keeps between launches. Write it in the
    /// application's `init`: the host reads exactly these keys from the store
    /// before the first view is built.
    ///
    ///     init() {
    ///         application.persistentKeys = [.lastGroup, .appearance]
    ///     }
    ///
    /// **A key left off this list is never read.** State declared with it
    /// still saves, so its value arrives one launch late.
    ///
    /// Design: docs/design/types/sessions.md#kept-keys-are-declared
    @State public var persistentKeys: [PersistentKey] = []

    /// A fresh instance, for providing a fake to one branch with
    /// `.environment(...)`. It opens scenes as the application's own does.
    public init() {}

    /// Opens another session of the application: a new scene, its main window
    /// first - what *File ▸ New WindowScene* does, asked from the interface.
    ///
    /// - Throws: `WindowError.unsupported` where the platform opens no second
    ///   window - a phone.
    public nonisolated(nonsending) func openScene() async throws {
        try Scenes.shared.openScene()
    }

    /// Forgets what an application wrote - what a registration starts from, so
    /// a second one inherits none of the first one's animation or keys.
    func forget() {
        animation = .none
        persistentKeys = []
    }
}
