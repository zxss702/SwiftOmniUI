//
//  InspectorPage.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

/// The page of an inspector's own window.
struct InspectorPage: View {
    /// The scene it looks at, by its number.
    let scene: String

    /// The window it is the page of.
    @Environment private var window: WindowSession

    /// The page itself.
    @Environment private var page: PageSession

    
    /// The built content.
    public var body: some View { AnyView(content) }


    
    private var content: any View {
        InspectorView(scene: scene, place: .window, wide: true)
            .onAppear {
                page.background = Look.ground
                window.title = "Inspector"
                window.width = 900           // the renders and the one chosen, side by side
                window.height = 760          // a tree of some depth
                window.minimumWidth = 560    // below this the two halves no longer read
                window.minimumHeight = 420   // below this the tree has no room

                // One more place the inspector shows.
                InspectorModel.shared.windows += 1
                InspectorModel.shared.record()
            }
            .onDisappear {
                // Recording stops once nothing shows.
                InspectorModel.shared.windows -= 1
                InspectorModel.shared.settle()
            }
    }
}
