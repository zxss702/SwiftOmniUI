//
//  HostRenderTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/13.
//  Update by 知阳 on 2026/12/16.
//

import XCTest
@_spi(Host) @testable import SwiftOmniUICore

/// The typed host boundary carries every part of the sparse patch. A native
/// host may ignore a capability it has not implemented yet, but the boundary
/// must not make that capability impossible to add.
@MainActor final class HostRenderTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Renderer.shared.clearInvalidation()
    }

    func testAHostPatchCarriesTheWholeSparseChange() throws {
        var child = HostPatch(id: .auto(8), type: .text)
        child.fresh = true
        child.properties[.text] = .string("Ready")

        var patch = HostPatch(id: .manual("save"), type: .button)
        patch.replace = true
        patch.fresh = true
        patch.properties[.text] = .string("Save")
        patch.clearedProperties = [.padding]
        patch.animation = HostLayoutMotion(
            animation: .spring(milliseconds: 240, damping: 0.8),
            lanes: [.x, .height])
        patch.transitions[.opacity] = HostTransition(animation: .eased(120, .linear))
        patch.events = .replace([.clicked: 23])
        patch.children = .arranged([child])

        XCTAssertEqual(patch.id, .manual("save"))
        XCTAssertEqual(patch.type, .button)
        XCTAssertTrue(patch.replace)
        XCTAssertEqual(patch.properties[.text], .string("Save"))
        XCTAssertEqual(patch.clearedProperties, [.padding])
        XCTAssertEqual(patch.animation?.animation.law, .spring)
        XCTAssertEqual(patch.animation?.animation.millis, 240)
        XCTAssertEqual(patch.animation?.animation.factor, 0.8)
        XCTAssertEqual(patch.animation?.lanes, [.x, .height])
        XCTAssertEqual(patch.transitions[.opacity]?.animation.millis, 120)

        guard case .replace(let events)? = patch.events else {
            return XCTFail("expected a complete event replacement")
        }
        XCTAssertEqual(events[.clicked], 23)

        guard case .arranged(let children) = patch.children else {
            return XCTFail("expected a complete child arrangement")
        }
        let carriedChild = try XCTUnwrap(children.first)
        XCTAssertEqual(carriedChild.id, .auto(8))
        XCTAssertEqual(carriedChild.type, .text)
        XCTAssertEqual(carriedChild.properties[.text], .string("Ready"))
    }

    func testAHostPatchDistinguishesUnchangedFromEmptyReplacements() {
        let unchanged = HostPatch(id: .auto(1), type: .button)

        XCTAssertNil(unchanged.events)
        guard case .unchanged = unchanged.children else {
            return XCTFail("an absent child field must mean unchanged")
        }

        var cleared = HostPatch(id: .auto(1), type: .button)
        cleared.events = .replace([:])
        cleared.children = .arranged([])

        guard case .replace(let events)? = cleared.events else {
            return XCTFail("expected an empty event replacement")
        }
        XCTAssertTrue(events.isEmpty)

        guard case .arranged(let children) = cleared.children else {
            return XCTFail("expected an empty child arrangement")
        }
        XCTAssertTrue(children.isEmpty)

        var sparse = HostPatch(id: .auto(1), type: .button)
        sparse.children = .changed([HostPatch(id: .auto(2), type: .text)])

        guard case .changed(let changed) = sparse.children else {
            return XCTFail("expected only the changed descendant")
        }
        XCTAssertEqual(changed.map(\.id), [.auto(2)])
    }

    func testSettlingMergesLargeReorderedChildrenAndKeepsPlacementTransaction() {
        var earlier = HostPatch(id: .manual("lazy"), type: .lazyVStack)
        earlier.children = .arranged((0..<10_000).map { number in
            var row = HostPatch(id: .manual(String(number)), type: .text)
            row.properties[.text] = .string("Row \(number)")
            return row
        })
        let law = Animation.eased(200, .linear)
        earlier.layoutTransition = HostLayoutMotion(animation: law, lanes: .all)
        var later = HostPatch(id: earlier.id, type: earlier.type)
        later.children = .arranged((0..<10_000).reversed().map {
            HostPatch(id: .manual(String($0)), type: .text)
        })
        let merged = earlier.merging(later)
        XCTAssertEqual(merged.layoutTransition?.animation, law)
        XCTAssertEqual(merged.children.first?.id, .manual("9999"))
        XCTAssertEqual(merged.children.first?.properties[.text], .string("Row 9999"))
        XCTAssertEqual(merged.children.last?.properties[.text], .string("Row 0"))
    }

    func testSettlingGeometryPreservesTheUncommittedLayoutAnimation() {
        let law = Animation.eased(200, .linear)
        var authored = HostPatch(id: .manual("stack"), type: .hStack)
        authored.layoutTransition = HostLayoutMotion(animation: law, lanes: .all)
        var feedback = HostPatch(id: authored.id, type: authored.type)
        feedback.layoutTransition = HostLayoutMotion(animation: .none, lanes: [], followsPresentation: true)
        XCTAssertEqual(authored.merging(feedback).layoutTransition, authored.layoutTransition)

        var snap = feedback
        snap.layoutTransition = HostLayoutMotion(animation: .none, lanes: [])
        XCTAssertEqual(authored.merging(snap).layoutTransition, snap.layoutTransition)
    }

    func testANativeHostConnectsPlatformScenesBeforeRenderingThem() {
        Scenes.shared.reset()

        HostBoundary.connectScene(restoring: ["shade": .string("dusk")])
        HostBoundary.connectScene(restoring: [:])

        XCTAssertEqual(Scenes.shared.list.map(\.id), ["1", "2"])
        XCTAssertTrue(Scenes.shared.list.allSatisfy(\.handedOver))
    }

    func testANativeHostMovesTheApplicationSessionPhase() {
        HostBoundary.setApplicationPhase(.background)
        XCTAssertEqual(StandardEnvironment.app.phase, .background)

        HostBoundary.setApplicationPhase(.inactive)
        XCTAssertEqual(StandardEnvironment.app.phase, .inactive)
    }

    func testANativeHostReadsTheApplicationsPersistencePlanAndHydratesIt() {
        PersistentStore.shared.forgetAll()
        defer {
            PersistentStore.shared.forgetAll()
            StandardEnvironment.app.persistentKeys = []
        }
        let key = PersistentKey("host.colorScheme", of: String.self)
        let state = State(wrappedValue: "light", persistentKey: key)
        StandardEnvironment.app.persistentKeys = [key]

        XCTAssertEqual(HostBoundary.persistentKeys.map(\.name), ["host.colorScheme", "__swiftomniui.keys"])

        HostBoundary.restorePersistent(["host.colorScheme": .string("dark")])
        XCTAssertEqual(state.get(), "dark")
    }

    /// The tally a host prints to count leaks is the renderer's own count: a
    /// render adds one, and `alive` is every rendered element standing now.
    func testTheTallyReadsTheRenderersOwnCounts() {
        let before = HostBoundary.tally
        _ = HostBoundary.render(baseline: 0)
        let after = HostBoundary.tally

        XCTAssertEqual(after.renders, before.renders + 1)
        XCTAssertEqual(after.alive, Renderer.shared.liveNodes)
    }
}
