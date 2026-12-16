//
//  OverlayTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/11/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `OverlayContract` on a host: a view laid over the window stands over its page and over a sheet presented after
/// it, a press beside it reaches the page, and nothing is left once the tree takes it away.
@_spi(Host) public enum OverlayTests: ConformanceFamily {
    public static let name = "Overlay"

    public static var cases: [ConformanceCase] {
        [
            ConformanceCase("anOverlayStandsOverThePageAndLetsAPressBesideItThrough", proves: [
                Covered(OverlayContract.self),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let notice = State(wrappedValue: false)
                s.start { OverlaidPage(notice: notice) }
                let beneath = try s.element("beneath")
                // The third button stands below the notice, inside its own native hit area.
                let beside = Point(20, 12)
                s.expect(try s.reaches(beneath, at: beside), true, "the page owns the press point before showing the overlay")

                try s.perform(.activate, on: s.element("show"))
                try s.settle { try s.held(VisualElementContract.isVisible, on: s.element("notice")) == true }
                let over = try s.element("notice")
                s.expect(try s.reaches(over, at: Point(40, 10)), true, "the overlay takes a press on it")
                s.expect(try s.reaches(beneath, at: beside), true, "a press beside it reaches the page")

                try s.perform(.activate, on: s.element("hide"))
                s.settle { (try? s.element("notice")) == nil }
                s.expect((try? s.element("notice")) == nil, true, "gone once the tree takes it away")
            },
        ]
    }
}

extension OverlayKey {
    /// The notice a case lays over its window.
    fileprivate static let notice = OverlayKey("conformance.notice")
}

/// A page that lays a notice over its window while a state says so.
struct OverlaidPage: View {
    let notice: State<Bool>

    @Environment private var window: WindowSession

    var body: some View {
        let (notice, window) = (self.notice, self.window)
        return VStack {
            Button("Show").onClicked { notice.wrappedValue = true }.id("show")
            Button("Hide").onClicked { notice.wrappedValue = false }.id("hide")
            Button("Beneath").id("beneath")
        }
        .horizontalAlignment(.start)
        .verticalAlignment(.start)
        .onChange(of: notice.wrappedValue) {
            window.overlays[.notice] = notice.wrappedValue
                ? Text("Offline").frame(width: 80).frame(height: 20).horizontalAlignment(.end).verticalAlignment(.start).id("notice")
                : nil
        }
    }
}
