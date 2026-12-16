//
//  LayoutMotionTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/11/30.
//

@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) @testable import SwiftOmniUIHost
import XCTest

/// A layout's children travelling to their places: what a patch said travels, what the room or a read frame gave
/// arrives, and a child on its way bends, keeps its way, or stops as it leaves.
@MainActor
final class LayoutMotionTests: XCTestCase {
    func testFillingDecorationUsesAllocatedSizeWhileItsPositionStillAnimates() {
        let layout = HandWoundLayout()
        let decoration = Placed()
        layout.arrange([(decoration, 1, Rect(80, 0, 100, 40))], measured: [1], decorations: [1])
        layout.arrange([(decoration, 1, Rect(40, 0, 148, 80))], measured: [1], decorations: [1])
        XCTAssertEqual(decoration.placedFrame, Rect(80, 0, 148, 80),
                       "a filling decoration cannot retain its old width when its content receives more room")
        layout.frame(at: 100)
        XCTAssertEqual(decoration.placedFrame, Rect(60, 0, 148, 80))
        layout.arrange([(decoration, 1, Rect(40, 0, 124, 60))], patched: false,
                       measured: [1], followingPresentation: true, decorations: [1])
        XCTAssertEqual(decoration.placedFrame, Rect(60, 0, 124, 60))
        layout.frame(at: 200)
        XCTAssertEqual(decoration.placedFrame, Rect(40, 0, 124, 60))
        XCTAssertFalse(layout.animator.isMoving)
    }

    func testMeasurementRefinementsKeepTheOriginalDeadlineAndSampledVelocity() throws {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(0, x: 80))])
        layout.arrange([(moved, 1, Self.row(0, x: 40))])
        for (time, x) in [(100.0, 30.0), (150, 25)] {
            layout.frame(at: time)
            let standing = moved.placedFrame
            let before = try XCTUnwrap(layout.animator.animation(for: .placed(1))).position(at: time)
            layout.arrange([(moved, 1, Self.row(0, x: x))], patched: false, refining: true)
            let refined = try XCTUnwrap(layout.animator.animation(for: .placed(1)))
            XCTAssertEqual(refined.began, 0)
            XCTAssertEqual(refined.segmentBegan, time)
            XCTAssertEqual(moved.placedFrame, standing, "refinement cannot jump at its own first sample")
            XCTAssertEqual(refined.position(at: time).velocity[0], before.velocity[0], accuracy: 1e-9)
        }
        layout.frame(at: 200)
        XCTAssertEqual(moved.placedFrame, Self.row(0, x: 25))
        XCTAssertFalse(layout.animator.isMoving, "repeated measurement cannot extend the business animation")
    }

    func testPresentationSamplesKeepIndependentMotionAndItsOriginalDeadline() throws {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(0, x: 80))])
        layout.arrange([(moved, 1, Self.row(0, x: 40))])
        layout.frame(at: 50)
        let unchanged = moved.placedFrame
        layout.arrange([(moved, 1, Self.row(0, x: 40))], patched: false, followingPresentation: true)
        XCTAssertEqual(moved.placedFrame, unchanged, "another channel cannot finish an unchanged journey")
        let shifted = Self.row(0, x: 40, y: 20)
        layout.arrange([(moved, 1, shifted)], patched: false, followingPresentation: true)
        XCTAssertEqual(moved.placedFrame.x, 70, accuracy: 1e-9)
        XCTAssertEqual(moved.placedFrame.y, 20, accuracy: 1e-9)
        let running = try XCTUnwrap(layout.animator.animation(for: .placed(1)))
        XCTAssertEqual(running.began, 0)
        XCTAssertEqual(running.segmentBegan, 0)
        layout.frame(at: 100)
        XCTAssertEqual(moved.placedFrame.x, 60, accuracy: 1e-9)
        XCTAssertEqual(moved.placedFrame.y, 20, accuracy: 1e-9)
        layout.frame(at: 200)
        XCTAssertEqual(moved.placedFrame, shifted)
        XCTAssertFalse(layout.animator.isMoving)
    }

    func testShiftAndPresentationDeltaUseTheSameTargetCoordinateSystem() {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(0, x: 80))])
        layout.arrange([(moved, 1, Self.row(0, x: 40))])
        layout.frame(at: 50)
        layout.animation.shift(mounts: [1], by: Point(-10, -20))
        layout.arrange([(moved, 1, Self.row(0, x: 30, y: -15))], patched: false, followingPresentation: true)
        XCTAssertEqual(moved.placedFrame.x, 60, accuracy: 1e-9)
        XCTAssertEqual(moved.placedFrame.y, -15, accuracy: 1e-9)
        layout.frame(at: 200)
        XCTAssertEqual(moved.placedFrame, Self.row(0, x: 30, y: -15))
    }

    func testPassivePatchDuringParentResizeKeepsChildWidthAnimating() throws {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Rect(0, 0, 800, 400))], width: 800)
        layout.arrange([(moved, 1, Rect(0, 0, 640, 400))], width: 800)
        layout.frame(at: 50)
        XCTAssertEqual(moved.placedFrame.width, 760, accuracy: 1e-6)

        layout.places.animation = nil
        layout.arrange([(moved, 1, Rect(0, 0, 632, 400))], width: 792, followingPresentation: true)
        XCTAssertEqual(moved.placedFrame.width, 752, accuracy: 1e-6)
        let running = try XCTUnwrap(layout.animator.animation(for: .placed(1)))
        XCTAssertEqual(running.began, 0)
        layout.frame(at: 200)
        XCTAssertEqual(moved.placedFrame.width, 632, accuracy: 1e-6)
    }

    func testPresentationContractionNeverAllocatesNegativeSizes() throws {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Rect(80, 0, 100, 40))], measured: [1])
        layout.arrange([(moved, 1, Rect(40, 0, 200, 40))], measured: [1])
        layout.frame(at: 100)
        layout.arrange([(moved, 1, Rect(40, 0, 20, 40))], patched: false,
                       measured: [1], followingPresentation: true)
        XCTAssertEqual(moved.placedFrame.x, 60, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(moved.placedFrame.width, 0)
        XCTAssertEqual(try XCTUnwrap(layout.animator.animation(for: .placed(1))).began, 0)
        for time in [120.0, 160, 200] {
            layout.frame(at: time)
            XCTAssertGreaterThanOrEqual(moved.placedFrame.width, 0)
        }
        XCTAssertEqual(moved.placedFrame, Rect(40, 0, 20, 40))
    }

    func testBusinessPatchDuringPresentationCanStartItsOwnMotion() {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(0, x: 80))])
        layout.arrange([(moved, 1, Self.row(0, x: 40))], followingPresentation: true)
        layout.frame(at: 100)
        XCTAssertEqual(moved.placedFrame.x, 60, accuracy: 1e-9)
        layout.reducesMotion = true
        layout.arrange([(moved, 1, Self.row(0, x: 40))], patched: false, followingPresentation: true)
        XCTAssertEqual(moved.placedFrame.x, 40)
        XCTAssertFalse(layout.animator.isMoving)
    }

    func testPresentationRebaseDoesNotResampleAtArrangeTime() {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(0, x: 80))])
        layout.arrange([(moved, 1, Self.row(0, x: 40))])
        layout.frame(at: 50)
        layout.setClock(to: 150)
        layout.arrange([(moved, 1, Self.row(0, x: 40, y: 10))], patched: false, followingPresentation: true)
        XCTAssertEqual(moved.placedFrame.x, 70, accuracy: 1e-9,
                       "Arrange must preserve the display cycle's shared sample")
        XCTAssertEqual(moved.placedFrame.y, 10, accuracy: 1e-9)
        layout.frame(at: 200)
        XCTAssertEqual(moved.placedFrame, Self.row(0, x: 40, y: 10))
    }

    func testDescribedHeightOwnsVerticalGeometryWhileThePatchMovesHorizontally() {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(0, x: 80))])
        layout.arrange([(moved, 1, Self.row(0, x: 40, height: 64))], presentedLanes: [.y, .height])
        XCTAssertEqual(moved.placedFrame.x, 80, accuracy: 1e-9)
        XCTAssertEqual(moved.placedFrame.height, 64, accuracy: 1e-9)
        layout.frame(at: 100)
        layout.arrange([(moved, 1, Self.row(0, x: 40, height: 84))], patched: false, followingPresentation: true)
        XCTAssertEqual(moved.placedFrame.x, 60, accuracy: 1e-9)
        XCTAssertEqual(moved.placedFrame.height, 84, accuracy: 1e-9)
        layout.frame(at: 200)
        XCTAssertEqual(moved.placedFrame.x, 40, accuracy: 1e-9)
    }

    func testDescribedChildHeightDoesNotDisableASiblingsVerticalReorder() {
        let layout = HandWoundLayout()
        let editor = Placed(), sibling = Placed()
        layout.arrange([(editor, 1, Self.row(0)), (sibling, 2, Self.row(3))])
        layout.arrange([(editor, 1, Self.row(0, height: 64)), (sibling, 2, Self.row(1))],
                       presentedItems: [1: [.y, .height]])
        XCTAssertEqual(editor.placedFrame.height, 64, accuracy: 1e-9)
        XCTAssertEqual(sibling.placedFrame.y, 120, accuracy: 1e-9)
        layout.frame(at: 100)
        layout.arrange([(editor, 1, Self.row(0, height: 84)), (sibling, 2, Self.row(1, y: 60))],
                       patched: false, followingPresentation: true)
        XCTAssertEqual(editor.placedFrame.height, 84, accuracy: 1e-9)
        XCTAssertEqual(sibling.placedFrame.y, 100, accuracy: 1e-9,
                       "the sibling keeps halfway progress plus the described height delta")
        layout.frame(at: 200)
        XCTAssertEqual(sibling.placedFrame.y, 60, accuracy: 1e-9)
    }

    func testDescribedHeightTakesOverAnExistingJourneyBeforeTheSameTargetCheck() throws {
        let layout = HandWoundLayout()
        let editor = Placed(), sibling = Placed()
        layout.arrange([(editor, 1, Rect(80, 0, 100, 100)), (sibling, 2, Rect(0, 0, 100, 100))])
        layout.arrange([(editor, 1, Rect(40, 0, 100, 200)), (sibling, 2, Rect(0, 0, 100, 200))])
        layout.frame(at: 100)
        XCTAssertEqual(editor.placedFrame, Rect(60, 0, 100, 150))

        for _ in 0..<3 {
            layout.arrange([(editor, 1, Rect(40, 0, 100, 200)), (sibling, 2, Rect(0, 0, 100, 200))],
                           patched: false, followingPresentation: true, presentedItems: [1: [.height]])
            XCTAssertEqual(editor.placedFrame, Rect(60, 0, 100, 200),
                           "the described sample owns height even when it equals the old destination")
            XCTAssertEqual(sibling.placedFrame.height, 150, accuracy: 1e-9)
        }
        let running = try XCTUnwrap(layout.animator.animation(for: .placed(1)))
        XCTAssertEqual(running.from[3], 200)
        XCTAssertEqual(running.velocity[3], 0)
        XCTAssertEqual(running.began, 0)
        XCTAssertEqual(running.segmentBegan, 0)

        layout.frame(at: 150)
        layout.arrange([(editor, 1, Rect(40, 0, 100, 210)), (sibling, 2, Rect(0, 0, 100, 200))],
                       patched: false, followingPresentation: true, presentedItems: [1: [.height]])
        XCTAssertEqual(editor.placedFrame, Rect(50, 0, 100, 210))
        XCTAssertEqual(sibling.placedFrame.height, 175, accuracy: 1e-9,
                       "handing off one child's height must preserve another child's height journey")
        layout.frame(at: 200)
        XCTAssertEqual(editor.placedFrame, Rect(40, 0, 100, 210))
        XCTAssertEqual(sibling.placedFrame.height, 200)
        XCTAssertFalse(layout.animator.isMoving)
    }

    func testDescribedHeightRetiresAPlacementJourneyWithNoIndependentLanes() {
        let layout = HandWoundLayout()
        let editor = Placed()
        layout.arrange([(editor, 1, Rect(0, 0, 100, 100))])
        layout.arrange([(editor, 1, Rect(0, 0, 100, 200))])
        layout.frame(at: 100)
        XCTAssertEqual(editor.placedFrame.height, 150)
        layout.arrange([(editor, 1, Rect(0, 0, 100, 200))], patched: false,
                       followingPresentation: true, presentedLanes: [.height])
        XCTAssertEqual(editor.placedFrame.height, 200)
        XCTAssertFalse(layout.animator.isMoving)
        layout.frame(at: 150)
        layout.arrange([(editor, 1, Rect(0, 0, 100, 190))], patched: false,
                       followingPresentation: true, presentedLanes: [.height])
        XCTAssertEqual(editor.placedFrame.height, 190)
        XCTAssertFalse(layout.animator.isMoving, "a later described sample cannot revive the previous height journey")
    }

    func testAStatedHeightTakesOverAnExistingJourneyWithoutStoppingHorizontalMotion() {
        let layout = HandWoundLayout()
        let editor = Placed()
        let target = Rect(40, 0, 100, 200)
        layout.arrange([(editor, 1, Rect(80, 0, 100, 100))])
        layout.arrange([(editor, 1, target)])
        layout.frame(at: 100)
        XCTAssertEqual(editor.placedFrame, Rect(60, 0, 100, 150))
        layout.arrange([(editor, 1, target)], patched: false, heights: [1: 200],
                       followingPresentation: true, presentedItems: [1: [.height]])
        XCTAssertEqual(editor.placedFrame, Rect(60, 0, 100, 200))
        layout.frame(at: 150)
        layout.arrange([(editor, 1, target)], patched: false, heights: [1: 200],
                       followingPresentation: true, presentedItems: [1: [.height]])
        XCTAssertEqual(editor.placedFrame, Rect(50, 0, 100, 200))
        layout.frame(at: 200)
        XCTAssertEqual(editor.placedFrame, target)
        XCTAssertFalse(layout.animator.isMoving)

        // Removing the explicit height returns ownership to layout animation.
        layout.arrange([(editor, 1, Rect(40, 0, 100, 100))])
        layout.frame(at: 300)
        XCTAssertEqual(editor.placedFrame.height, 150)
        layout.frame(at: 400)
        XCTAssertEqual(editor.placedFrame.height, 100)
        XCTAssertFalse(layout.animator.isMoving)
    }

    func testARefinementAfterTheOriginalDeadlineArrivesOnItsFirstCommit() {
        let animator = Animator()
        var now = 0.0
        let motion = LayoutMotion(animator: animator, now: { now }, reducesMotion: { false })
        let moved = Placed()
        motion.place(moved, mount: 1, at: Self.row(0, x: 80), stated: [], fadeIn: nil, in: Arrangement())
        motion.place(moved, mount: 1, at: Self.row(0, x: 40), stated: [], fadeIn: nil,
                     in: Arrangement(law: .eased(200, .linear), lanes: .all))
        now = 201 // The animator has not advanced and removed its old seat yet.
        let target = Self.row(0, x: 30)
        motion.place(moved, mount: 1, at: target, stated: [], fadeIn: nil, in: Arrangement(refines: true))
        XCTAssertEqual(moved.placedFrame, target)
        XCTAssertFalse(animator.isMoving)
    }

    func testAHeightAllocationChangeUsesTheSameRuleAsAWidthChange() {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(0, x: 80))], height: 200)
        layout.arrange([(moved, 1, Self.row(0, x: 40))], height: 200)
        layout.frame(at: 50)
        let target = Self.row(0, x: 30)
        layout.arrange([(moved, 1, target)], patched: false, refining: true, height: 220)
        XCTAssertEqual(moved.placedFrame, target)
        XCTAssertFalse(layout.animator.isMoving)
    }

    func testDeferredLazyRealizationKeepsTheDataTransactionButLaterContentClearsIt() throws {
        let runtime = HostRuntime.still()
        var first = HostPatch(id: .manual("lazy"), type: .lazyVStack)
        first.animation = HostLayoutMotion(animation: .none, lanes: .all)
        runtime.tree.apply(first, complete: true)
        let element = try XCTUnwrap(runtime.tree.root)
        let law = Animation.eased(200, .linear)
        var data = HostPatch(id: element.id, type: element.type)
        data.lazyContentChanged = true
        data.layoutTransition = HostLayoutMotion(animation: law, lanes: .all)
        runtime.tree.apply(data, complete: false)
        var viewport = HostPatch(id: element.id, type: element.type)
        viewport.lazyRequestGeneration = 1
        viewport.lazyContentChanged = true
        viewport.children = .arranged([HostPatch(id: .manual("row"), type: .text)])
        runtime.tree.apply(viewport, complete: false)
        XCTAssertEqual(element.animation?.animation, law, "the rows finish the transaction that requested them")
        data.layoutTransition = nil
        runtime.tree.apply(data, complete: false)
        XCTAssertEqual(element.animation?.animation, Animation.none, "the standing configuration survives the transaction")
    }

    func testBusinessFrameReadArrivesEvenDuringAnExistingLayoutAnimation() {
        for y in [2.0, 0.25] {
            let layout = HandWoundLayout()
            let moved = Placed()
            layout.arrange([(moved, 1, Self.row(0, x: 80, y: 2))])
            layout.arrange([(moved, 1, Self.row(0, x: 40, y: 2))])
            layout.frame(at: 100)
            layout.places.framesRead = true
            let target = Self.row(0, x: 40, y: y)
            layout.arrange([(moved, 1, target)], patched: false)
            XCTAssertEqual(moved.placedFrame, target)
            XCTAssertFalse(layout.animator.isMoving)
        }
    }

    func testStationaryGeometryCorrectionKeepsTheOtherAxisOnItsOriginalTimeline() throws {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(0, x: 80, y: 2))])
        layout.arrange([(moved, 1, Self.row(0, x: 40, y: 2))])
        layout.frame(at: 100)
        let corrected = Self.row(0, x: 40, y: 0.25)
        layout.arrange([(moved, 1, corrected)], width: 400, patched: false)
        XCTAssertEqual(moved.placedFrame.x, 60, accuracy: 1e-9)
        XCTAssertEqual(moved.placedFrame.y, 0.25, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(layout.animator.animation(for: .placed(1))).began, 0)
        layout.frame(at: 150)
        XCTAssertEqual(moved.placedFrame.x, 50, accuracy: 1e-9)
        layout.frame(at: 200)
        XCTAssertEqual(moved.placedFrame, corrected)
        XCTAssertFalse(layout.animator.isMoving)
    }

    func testInternalFrameReportsKeepLayoutMotionWhileExternalReadsStillArrive() throws {
        for event in [Event.textFrameChanged, .layoutFrameChanged, .frameChanged] {
            let runtime = HostRuntime.still()
            var text = HostPatch(id: .manual("text"), type: .text)
            text.events = .replace([event: 1])
            var stack = HostPatch(id: .manual("stack"), type: .vStack)
            stack.children = .arranged([text])
            runtime.tree.apply(stack, complete: true)
            let root = try XCTUnwrap(runtime.tree.root)
            let words = try XCTUnwrap(root.children.first)
            XCTAssertTrue(words.readsOwnFrame)
            XCTAssertEqual(root.framesRead, event == .frameChanged)
            let layout = HandWoundLayout()
            layout.places.framesRead = root.framesRead
            let moved = Placed()
            layout.arrange([(moved, 1, Self.row(1))])
            layout.arrange([(moved, 1, Self.row(0))])
            XCTAssertEqual(moved.placedFrame.y, event == .frameChanged ? 0 : 40)
            layout.frame(at: 100)
            XCTAssertEqual(moved.placedFrame.y, event == .frameChanged ? 0 : 20)
            layout.frame(at: 200)
            XCTAssertEqual(moved.placedFrame.y, 0)
        }
    }

    /// A child a patch moves starts from where it stood, travels on the layout's law, and lands exactly on its new
    /// place; the first arrangement is an arrival.
    func testAChildAPatchMovesTravelsToItsNewPlace() {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 2, Self.row(1))])
        XCTAssertEqual(moved.placedFrame, Self.row(1), "the first arrangement is an arrival")

        layout.arrange([(moved, 2, Self.row(0))])
        XCTAssertEqual(moved.placedFrame, Self.row(1), "a child starts from where it stood")

        layout.frame(at: 100)
        XCTAssertEqual(moved.placedFrame.y, 20, accuracy: 1e-9, "halfway through a linear 200 ms animation")

        layout.frame(at: 200)
        XCTAssertEqual(moved.placedFrame, Self.row(0), "and it lands exactly")
        XCTAssertFalse(layout.animator.isMoving)
    }

    func testAnchorCorrectionTranslatesAnExistingAnimationWithoutRestartingIt() {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(0, x: 80, y: 400))])
        layout.arrange([(moved, 1, Self.row(0, x: 120, y: 360))])
        layout.frame(at: 80)
        XCTAssertEqual(moved.placedFrame.y, 384, accuracy: 1e-9)

        layout.animation.shift(mounts: [1], by: Point(-20, -40))
        XCTAssertEqual(moved.placedFrame.x, 76, accuracy: 1e-9)
        XCTAssertEqual(moved.placedFrame.y, 344, accuracy: 1e-9)
        layout.arrange([(moved, 1, Self.row(0, x: 100, y: 320))], patched: false)
        layout.frame(at: 100)
        XCTAssertEqual(moved.placedFrame.x, 80, accuracy: 1e-9)
        XCTAssertEqual(moved.placedFrame.y, 340, accuracy: 1e-9)
        layout.frame(at: 200)
        XCTAssertEqual(moved.placedFrame.x, 100, accuracy: 1e-9)
        XCTAssertEqual(moved.placedFrame.y, 320, accuracy: 1e-9)
        XCTAssertFalse(layout.animator.isMoving)
    }

    /// A child whose place travels is told where it is bound as it sets out - a view laying out words lays them out
    /// at that size, never at the widths it passes through - and bound nowhere once it lands or merely arrives.
    func testATravellingChildIsToldWhereItIsBound() {
        let layout = HandWoundLayout()
        let words = Placed()
        let narrow = Rect(x: 0, y: 0, width: 94, height: 21)
        let wide = Rect(x: 0, y: 0, width: 100, height: 21)
        layout.arrange([(words, 2, narrow)], measured: [2])
        XCTAssertNil(words.bound, "an arrival is bound nowhere")

        layout.arrange([(words, 2, wide)], measured: [2])
        XCTAssertEqual(words.placedFrame.width, 94, "its width travels")
        XCTAssertEqual(words.bound, wide)

        layout.frame(at: 100)
        XCTAssertEqual(words.bound, wide, "the whole way")

        layout.frame(at: 200)
        XCTAssertEqual(words.placedFrame, wide)
        XCTAssertNil(words.bound, "and nowhere once it stands")
    }

    /// A child that joins a standing layout is at its place at once and fades in under the layout's law; the
    /// children of a first arrangement are simply there.
    func testAChildThatJoinsAStandingLayoutFadesIn() {
        let layout = HandWoundLayout()
        let first = Placed()
        layout.arrange([(first, 1, Self.row(0))])
        XCTAssertEqual(layout.fades, [:], "a first arrangement does not fade")

        let joined = Placed()
        layout.arrange([(first, 1, Self.row(0)), (joined, 2, Self.row(1))])

        XCTAssertEqual(joined.placedFrame, Self.row(1))
        XCTAssertEqual(layout.fades, [2: .eased(200, .linear)])
        XCTAssertFalse(layout.animator.isMoving, "nothing travels to where it already is")
    }

    /// Where the user asks for less movement, every child arrives and none fades in.
    func testWithLessMotionEveryChildArrives() {
        let layout = HandWoundLayout()
        layout.reducesMotion = true
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(1))])

        layout.arrange([(moved, 1, Self.row(0)), (Placed(), 2, Self.row(1))])

        XCTAssertEqual(moved.placedFrame, Self.row(0))
        XCTAssertEqual(layout.fades, [:])
        XCTAssertFalse(layout.animator.isMoving)
    }

    /// A room that resizes holds nothing different: its children follow it exactly, with or without a patch,
    /// because a child that glides after the user's own hand is late on every frame.
    func testARoomThatResizesPlacesItsChildrenAtOnce() {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(0, x: 150))], width: 200)

        layout.arrange([(moved, 1, Self.row(0, x: 350))], width: 400, patched: false)
        XCTAssertEqual(moved.placedFrame, Self.row(0, x: 350), "the child follows the room exactly")

        layout.arrange([(moved, 1, Self.row(0, x: 150))], width: 200, patched: false)
        XCTAssertEqual(moved.placedFrame, Self.row(0, x: 150), "its width is its parent's to say, patch or not")
        XCTAssertFalse(layout.animator.isMoving, "a resize starts no animation")
    }

    func testAStatePatchKeepsPlacementMotionWhenTheLayoutRoomChanges() throws {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(0, x: 80))], width: 200)
        layout.arrange([(moved, 1, Self.row(0, x: 40))], width: 400)
        layout.frame(at: 100)
        XCTAssertEqual(moved.placedFrame.x, 60, accuracy: 1e-9)
        XCTAssertTrue(layout.animator.isMoving)
        layout.frame(at: 200)
        XCTAssertEqual(moved.placedFrame.x, 40, accuracy: 1e-9)
        XCTAssertFalse(layout.animator.isMoving)
    }

    /// Where a frame under a layout is read, every child arrives: each frame of an animation would hand what reads
    /// the frame a room nobody chose.
    func testALayoutWhoseFramesAreReadPlacesItsChildrenAtOnce() {
        let layout = HandWoundLayout()
        layout.places.framesRead = true
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(1))])

        layout.arrange([(moved, 1, Self.row(0))])

        XCTAssertEqual(moved.placedFrame, Self.row(0))
        XCTAssertFalse(layout.animator.isMoving)
    }

    /// A size a child states for itself arrives at once - it is either still or moving on its own - while the
    /// place it changes still travels.
    func testAStatedSizeArrivesWhileThePlaceItMovesTravels() {
        let layout = HandWoundLayout()
        let grown = Placed()
        let below = Placed()
        layout.arrange([(grown, 1, Self.row(0)), (below, 2, Self.row(1))])

        layout.arrange([
            (grown, 1, Self.row(0, height: 80)),
            (below, 2, Rect(x: 0, y: 80, width: 100, height: 60)),
        ], heights: [1: 80, 2: 60], presentedItems: [1: [.height], 2: [.height]])

        XCTAssertEqual(grown.placedFrame, Self.row(0, height: 80), "the stated height arrives")
        XCTAssertEqual(below.placedFrame, Rect(x: 0, y: 40, width: 100, height: 60), "the child below sets out")

        layout.frame(at: 100)
        XCTAssertEqual(below.placedFrame.y, 60, accuracy: 1e-9, "and travels to its new place")
        XCTAssertEqual(below.placedFrame.height, 60, "at the height it states")
    }

    /// A layout told to move nothing places its children at once, and a child that joins it is simply there.
    func testALayoutToldToMoveNothingPlacesAtOnce() {
        let layout = HandWoundLayout(animation: HostLayoutMotion(animation: .none, lanes: .all))
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(1))])

        layout.arrange([(moved, 1, Self.row(0)), (Placed(), 2, Self.row(1))])

        XCTAssertEqual(moved.placedFrame, Self.row(0))
        XCTAssertEqual(layout.fades, [:])
        XCTAssertFalse(layout.animator.isMoving)
    }

    /// A layout that says nothing of its own, or that inherits, travels the way the application says.
    func testALayoutThatSaysNothingTravelsTheApplicationsWay() {
        for said in [nil, HostLayoutMotion(animation: .inherited, lanes: .all)] {
            let layout = HandWoundLayout(animation: said)
            layout.animation.applicationMotion = .eased(200, .linear)
            let moved = Placed()
            layout.arrange([(moved, 1, Self.row(1))])

            layout.arrange([(moved, 1, Self.row(0))])
            layout.frame(at: 100)

            XCTAssertEqual(moved.placedFrame.y, 20, accuracy: 1e-9, "on the application's law: \(String(describing: said))")
        }
    }

    /// The same place asked for again - an arrangement with nothing new - keeps the animation under way rather
    /// than starting it over.
    func testTheSamePlaceAskedForAgainKeepsItsAnimation() {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(1))])
        layout.arrange([(moved, 1, Self.row(0))])
        layout.frame(at: 100)

        layout.arrange([(moved, 1, Self.row(0))], patched: false)
        XCTAssertEqual(moved.placedFrame.y, 20, accuracy: 1e-9, "it stays where it has reached")

        layout.frame(at: 150)
        XCTAssertEqual(moved.placedFrame.y, 10, accuracy: 1e-9, "on the same way, at the same time")
    }

    /// A place that changes mid-animation bends the animation from where the child stands, at the speed it has,
    /// rather than starting it again from where it was going.
    func testAPlaceChangedMidAnimationBendsFromWhereTheChildStands() throws {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(0))])
        layout.arrange([(moved, 1, Self.row(0, y: 100))])
        layout.frame(at: 100)
        XCTAssertEqual(moved.placedFrame.y, 50, accuracy: 1e-9)

        layout.arrange([(moved, 1, Self.row(0, y: 200))])
        XCTAssertEqual(moved.placedFrame.y, 50, accuracy: 1e-9, "it bends from where it stands")
        let bent = try XCTUnwrap(layout.animator.animation(for: .placed(1)))
        XCTAssertEqual(bent.velocity[1], 0.5, accuracy: 1e-9, "at the speed it has")

        layout.frame(at: 150)
        XCTAssertGreaterThan(moved.placedFrame.y, 50, "and goes on, never back")
        XCTAssertLessThan(moved.placedFrame.y, 200)

        layout.frame(at: 300)
        XCTAssertEqual(moved.placedFrame, Self.row(0, y: 200))
        XCTAssertFalse(layout.animator.isMoving)
    }

    /// A child that leaves takes its animation with it: nothing moves a place for an element the tree no longer
    /// holds.
    func testAChildThatLeavesEndsItsAnimation() {
        let layout = HandWoundLayout()
        let moved = Placed()
        layout.arrange([(moved, 1, Self.row(0))])
        layout.arrange([(moved, 1, Self.row(0, y: 100))])
        layout.frame(at: 100)

        layout.animation.remove(mount: 1)
        layout.frame(at: 150)

        XCTAssertFalse(layout.animator.isMoving)
        XCTAssertEqual(moved.placedFrame.y, 50, accuracy: 1e-9, "it is moved no more")
    }

    /// The place of a 100 x 40 row: the `index`th down a stack unless `y` says where.
    private static func row(_ index: Int, x: Double = 0, y: Double? = nil, height: Double = 40) -> Rect {
        Rect(x: x, y: y ?? Double(index) * 40, width: 100, height: height)
    }
}

/// A view that stands where it is placed.
@MainActor
private final class Placed: PlacedView {
    var placedFrame = Rect(x: 0, y: 0, width: 0, height: 0)

    /// Where its place travels, as it was last told.
    private(set) var bound: Rect?

    func travels(to destination: Rect?) {
        bound = destination
    }
}

/// One layout on a hand-wound clock: its arrangements, each after a patch unless it says otherwise, and its frames.
@MainActor
private final class HandWoundLayout {
    let animator = Animator()
    let places = TravellingPlaces()
    private(set) var animation: LayoutMotion!
    var reducesMotion = false

    /// The children that joined fading in, and the law each fades under.
    private(set) var fades: [UInt64: Animation] = [:]

    private var now = 0.0

    /// A layout whose patches say `animation`: 200 ms on a linear law, every side of a place.
    init(animation said: HostLayoutMotion? = HostLayoutMotion(animation: .eased(200, .linear), lanes: .all)) {
        animation = LayoutMotion(
            animator: animator, now: { [unowned self] in self.now },
            reducesMotion: { [unowned self] in self.reducesMotion })
        places.layoutMotion = animation
        places.animation = said
    }

    /// An arrangement `width` wide, after a patch where `patched`; every child states its width of 100 but the
    /// `measured`, and the heights `heights` gives by mount.
    func arrange(
        _ children: [(view: Placed, mount: UInt64, place: Rect)],
        width: Double = 300,
        patched: Bool = true,
        heights: [UInt64: Double] = [:],
        measured: Set<UInt64> = [], refining: Bool = false, height: Double? = nil,
        followingPresentation: Bool = false, presentedLanes: AnimationLanes = [],
        presentedItems: [UInt64: AnimationLanes] = [:], decorations: Set<UInt64> = []
    ) {
        if patched { places.patchArrived() }
        places.begin(width: width, refining: refining, height: height,
                     followingPresentation: followingPresentation, presentedLanes: presentedLanes, presentedItems: presentedItems)
        for child in children {
            var values = LayoutValues()
            values.width = measured.contains(child.mount) ? nil : 100
            values.height = heights[child.mount]
            values.isLayoutDecoration = decorations.contains(child.mount)
            places.place(child.view, mount: child.mount, at: child.place, values: values) { [unowned self] law, _ in
                self.fades[child.mount] = law
            }
        }
    }

    func setClock(to time: Double) { now = time }

    /// A display frame at `time`.
    func frame(at time: Double) {
        now = time
        animation.follow(animator.advance(to: time, reducesMotion: reducesMotion))
    }
}
