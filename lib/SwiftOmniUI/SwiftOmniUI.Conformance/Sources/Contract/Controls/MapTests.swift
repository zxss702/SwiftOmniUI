//
//  MapTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `MapContract` on a host: a map shows the region the tree gives it and the one an act moves it to, the kind of map
/// and what the user may do with it as the tree says, and a click on it heard where it fell.
@_spi(Host) public enum MapTests: ConformanceFamily {
    public static let name = "Map"

    public static var cases: [ConformanceCase] {
        [
            Aspects.standsAlone("Map"),
            ConformanceCase("aMapShowsTheRegionTheTreeGivesIt", proves: [
                Covered(MapContract.region),
            ]) { s in
                s.start { VStack { Map(latitude: 52.23, longitude: 21.01, radiusMeters: 5_000).frame(height: 300).id("map") } }

                let shown = try s.held(MapContract.region, on: s.element("map"))
                s.expect(Self.shows(shown, MapRegion(latitude: 52.23, longitude: 21.01, radiusMeters: 5_000)), true,
                         "shows \(String(describing: shown))")
            },
            ConformanceCase("anActMovesTheMapToARegion", proves: [
                Covered(MapContract.moveToRegion), Covered(MapContract.region),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let map = Aim(Map.self)
                let moved = Received<String>()
                s.start {
                    VStack {
                        Map(latitude: 52.23, longitude: 21.01, radiusMeters: 5_000).aim(map).frame(height: 300).id("map")
                        Button("Kraków").onClicked {
                            try await map.moveToRegion(latitude: 50.06, longitude: 19.94, radiusMeters: 2_000)
                            moved.values.append("moved")
                        }.id("move")
                    }
                }

                let krakow = MapRegion(latitude: 50.06, longitude: 19.94, radiusMeters: 2_000)
                try s.perform(.activate, on: s.element("move"))
                s.settle { moved.values == ["moved"] }
                try s.settle { Self.shows(try s.held(MapContract.region, on: s.element("map")), krakow) }
                s.expect(moved.values, ["moved"], "the act answered")
                let shown = try s.held(MapContract.region, on: s.element("map"))
                s.expect(Self.shows(shown, krakow), true, "shows \(String(describing: shown))")
            },
            ConformanceCase("aClickOnTheMapIsHeardWhereItFell", proves: [Covered(MapContract.mapClicked)]) { s in
                let heard = Received<Location>()
                s.start {
                    VStack {
                        Map(latitude: 52.23, longitude: 21.01, radiusMeters: 5_000)
                            .onEvent(MapContract.mapClicked) { heard.values.append($0) }.frame(height: 300).id("map")
                    }
                }

                try s.perform(.tap(count: 1), on: s.element("map"))
                s.settle { !heard.values.isEmpty }
                s.expect(heard.values.count, 1, "heard once")
            },
            Aspects.holds(MapContract.mapType, on: "Map", .street, then: .satellite),
            Aspects.holds(MapContract.isScrollEnabled, on: "Map", true, then: false),
            Aspects.holds(MapContract.isZoomEnabled, on: "Map", true, then: false),
            Aspects.holds(MapContract.isTrafficEnabled, on: "Map", false, then: true),
            Aspects.holds(MapContract.showsUserLocation, on: "Map", false, then: true),
        ]
    }

    /// Whether a map showing `shown` shows `asked`: within about a meter of its centre and a percent of its radius,
    /// as a map's engine fits a region to its view.
    /// Design: docs/design/host/maps.md#what-a-map-shows
    static func shows(_ shown: MapRegion?, _ asked: MapRegion) -> Bool {
        guard let shown else { return false }
        return abs(shown.latitude - asked.latitude) < 0.00001 && abs(shown.longitude - asked.longitude) < 0.00001
            && abs(shown.radiusMeters - asked.radiusMeters) <= asked.radiusMeters / 100
    }
}
