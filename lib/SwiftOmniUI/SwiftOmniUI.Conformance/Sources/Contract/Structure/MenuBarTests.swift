//
//  MenuBarTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `MenuBarContract` on a host: the menus the visible page writes stand on its window's bar with their entries,
/// choosing an item runs its handler, the bar shows what the page writes again, and follows the visible page.
@_spi(Host) public enum MenuBarTests: ConformanceFamily {
    public static let name = "MenuBar"

    public static var cases: [ConformanceCase] {
        [
            ConformanceCase("thePagesMenusStandOnItsWindowsBar", proves: [
                Covered(MenuBarContract.self), Covered(MenuContract.text), Covered(MenuItemElementContract.isEnabled, on: "MenuItem"),
            ]) { s in
                s.start { MenusPage(heard: Received()) }
                let window = try s.element(ofType: WindowSceneContract.nodeType)

                try s.settle { try s.menu(of: window) == "File[New;-;Recent[a.txt]];Edit[!Undo]" }
                s.expect(try s.menu(of: window), "File[New;-;Recent[a.txt]];Edit[!Undo]")
            },
            ConformanceCase("anItemChosenFromTheBarRunsItsHandler", proves: [
                Covered(MenuBarContract.self), Covered(MenuItemElementContract.clicked, on: "MenuItem"),
            ]) { s in
                let heard = Received<String>()
                s.start { MenusPage(heard: heard) }

                try s.perform(.activate, on: s.element("open a.txt"))
                s.settle { heard.values == ["open a.txt"] }
                try s.perform(.activate, on: s.element("new"))
                s.settle { heard.values.count == 2 }
                s.expect(heard.values, ["open a.txt", "new"])
            },
            ConformanceCase("theBarShowsTheMenusThePageWritesAgain", proves: [
                Covered(MenuBarContract.self),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                s.start { MenusPage(heard: Received()) }
                let window = try s.element(ofType: WindowSceneContract.nodeType)

                try s.perform(.activate, on: s.element("more"))
                try s.settle { try s.menu(of: window) == "File[New;-;Recent[a.txt;b.txt]];Edit[!Undo]" }
                s.expect(try s.menu(of: window), "File[New;-;Recent[a.txt;b.txt]];Edit[!Undo]")
            },
            ConformanceCase("theBarFollowsTheVisiblePage", proves: [Covered(MenuBarContract.self)]) { s in
                let path = State(wrappedValue: [Int]())
                s.start {
                    NavigationStack(path.projectedValue) {
                        MenusPage(heard: Received())
                    } destination: { _ in Text("Note") }
                }
                let window = try s.element(ofType: WindowSceneContract.nodeType)
                try s.settle { try s.menu(of: window) != "" }

                path.wrappedValue = [1]
                try s.settle { try s.menu(of: window) == "" }
                s.expect(try s.menu(of: window), "", "a page with no menus leaves none")

                path.wrappedValue = []
                try s.settle { try s.menu(of: window) != "" }
                s.expect(try s.menu(of: window), "File[New;-;Recent[a.txt]];Edit[!Undo]", "back, its menus stand again")
            },
        ]
    }
}

/// A page writing its menus into its session - File, with a submenu of what a state lists, and Edit - and saying
/// what the user chose.
struct MenusPage: View {
    let heard: Received<String>

    @State private var recent = ["a.txt"]
    @Environment private var page: PageSession

    private var menus: [Menu] {
        let heard = heard
        return [
            Menu("File") {
                MenuItem("New").onClicked { heard.values.append("new") }.id("new")
                Divider()
                Menu("Recent") {
                    ForEach(recent, id: \.self) { file in
                        MenuItem(file).onClicked { heard.values.append("open \(file)") }.id("open \(file)")
                    }
                }
            },
            Menu("Edit") { MenuItem("Undo").disabled(!false) },
        ]
    }

    var body: some View {
        let (page, recent, menus) = (self.page, $recent, self.menus)
        return VStack { Button("More").onClicked { recent.wrappedValue.append("b.txt") }.id("more") }
            .onAppear { page.menuBar = menus }
            .onChange(of: recent.wrappedValue) { page.menuBar = menus }
    }
}
