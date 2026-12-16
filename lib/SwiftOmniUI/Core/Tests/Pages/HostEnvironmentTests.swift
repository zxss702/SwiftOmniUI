//
//  HostEnvironmentTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/16.
//

import XCTest
@_spi(Host) @testable import SwiftOmniUICore

/// Reads the locale - the view a report should rebuild.
private struct LocaleLabel: View {
    @Environment var locale: LocaleInfo

    var body: some View {
        ModifiedContent(node: label("\(locale.language)-\(locale.region)"))
    }
}

/// Reads nothing of the environment - the view a report must leave alone.
private struct Bystander: View {
    let builds: Builds

    var body: some View {
        builds.count += 1
        return ModifiedContent(node: label("still"))
    }
}

private final class Builds {
    var count = 0
}

private struct AppShaped {
    @Environment var locale: LocaleInfo
    @Environment var app: ApplicationSession
}

@MainActor final class HostEnvironmentTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Renderer.shared.clearInvalidation()
    }

    override func tearDown() {
        StandardEnvironment.appInfo.name = ""
        StandardEnvironment.appInfo.packageName = ""
        StandardEnvironment.appInfo.versionString = ""
        StandardEnvironment.appInfo.buildString = ""
        StandardEnvironment.appInfo.colorScheme = .system
        StandardEnvironment.app.phase = .active
        StandardEnvironment.locale.language = ""
        StandardEnvironment.locale.region = ""
        StandardEnvironment.locale.name = ""
        StandardEnvironment.locale.timeZone = ""
        StandardEnvironment.locale.uses24HourClock = false
        StandardEnvironment.locale.firstDayOfWeek = .sunday
        StandardEnvironment.locale.isMetric = true
        StandardEnvironment.locale.layoutDirection = .leftToRight
        Renderer.shared.clearInvalidation()
        super.tearDown()
    }

    private var changed: Set<ObjectIdentifier> { Renderer.shared.pendingChanges }

    func testStandardProvidersResolveWithNothingProvided() {
        HostBoundary.setLocaleInfo(HostLocaleInfo(
            language: "en", region: "US", name: "en-US", timeZone: "UTC",
            uses24HourClock: false, firstDayOfWeek: .sunday, isMetric: false, layoutDirection: .leftToRight))

        let renders = Renders()
        let patch = renders.render(LocaleLabel().node)
        XCTAssertEqual(patch.props["text"], .string("en-US"))
    }

    func testHostReportRebuildsOnlyViewsThatReadTheChangedProvider() {
        let builds = Builds()
        let renders = Renders()
        let tree = VStack {
            LocaleLabel()
            Bystander(builds: builds)
        }.node

        _ = renders.render(tree)
        XCTAssertEqual(builds.count, 1)

        Renderer.shared.clearInvalidation()
        HostBoundary.setLocaleInfo(HostLocaleInfo(
            language: "pl", region: "PL", name: "pl-PL", timeZone: "Europe/Warsaw",
            uses24HourClock: true, firstDayOfWeek: .monday, isMetric: true, layoutDirection: .leftToRight))

        let patch = renders.render(tree, changed: changed)
        XCTAssertEqual(patch.subtree.first { $0.props["text"] != nil }?.props["text"], .string("pl-PL"))
        XCTAssertEqual(builds.count, 1, "bystander did not rebuild")
    }

    func testEnvironmentOverrideWinsOverStandardProvider() {
        let fake = LocaleInfo()
        fake.language = "ja"
        fake.region = "JP"

        let renders = Renders()
        let patch = renders.render(LocaleLabel().environment(fake).node)
        XCTAssertEqual(patch.props["text"], .string("ja-JP"))
    }

    func testAppShapedSlotsResolveOutsideRender() {
        let app = AppShaped()
        XCTAssertTrue(app.locale === StandardEnvironment.locale)
        XCTAssertTrue(app.app === StandardEnvironment.app)
    }

    func testApplicationInfoAndColorSchemeReportsLand() {
        HostBoundary.setApplicationInfo(HostApplicationInfo(
            name: "Notes", packageName: "com.example.notes", versionString: "1.2", buildString: "42"))
        HostBoundary.setColorScheme(.dark)

        XCTAssertEqual(StandardEnvironment.appInfo.name, "Notes")
        XCTAssertEqual(StandardEnvironment.appInfo.packageName, "com.example.notes")
        XCTAssertEqual(StandardEnvironment.appInfo.versionString, "1.2")
        XCTAssertEqual(StandardEnvironment.appInfo.buildString, "42")
        XCTAssertEqual(StandardEnvironment.appInfo.colorScheme, .dark)
    }
}
