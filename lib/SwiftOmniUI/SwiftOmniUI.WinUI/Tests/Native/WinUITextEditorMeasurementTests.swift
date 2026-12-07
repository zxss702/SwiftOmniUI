// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIWinUI
import Observation
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import XCTest

final class WinUITextEditorMeasurementTests: XCTestCase {
    func testAsymmetricContentPaddingMovesNativeTextWithoutMovingTheEditor() throws {
        try onUIThread {
            let padding = State<EdgeInsets?>(wrappedValue: nil)
            let words = State(wrappedValue: "word")
            let width = State(wrappedValue: 240.0)
            let host = WinUIRenderer.running(reducesMotion: true) {
                TextEditor(text: words.projectedValue)
                    .modified { node in
                        if let insets = padding.wrappedValue {
                            node.write(PaddingElementContract.contentPadding, insets)
                        }
                    }
                    .frame(width: width.wrappedValue, height: 112)
            }
            let view = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let window = try XCTUnwrap(host.window)
            let native = view.handle
            let allocation = view.layoutHandle
            let windowHandle = window.handle
            XCTAssertTrue(swiftomniui_winui_focus(native, true))
            host.settle { swiftomniui_winui_focused(native) }
            @MainActor func geometry() -> [Double] {
                var actual = [Double](repeating: 0, count: 7)
                return swiftomniui_winui_editor_text_geometry(native, &actual) ? actual : []
            }
            @MainActor func checkIdentity() {
                XCTAssertTrue(host.views(WinUITextEditorView.self).first === view)
                XCTAssertTrue(host.window === window)
                XCTAssertEqual(window.handle, windowHandle)
                XCTAssertEqual(view.handle, native)
                XCTAssertEqual(view.layoutHandle, allocation)
                XCTAssertTrue(swiftomniui_winui_focused(native))
            }
            host.settle { geometry().last ?? 0 > 0 }
            let baseline = geometry()
            XCTAssertEqual(baseline.count, 7)
            guard baseline.count == 7 else { return }
            let ideal = view.measure(width: nil, height: nil)
            let outer = view.controlFrame
            XCTAssertEqual(outer.width, 240, accuracy: 1)
            XCTAssertEqual(outer.height, 112, accuracy: 1)
            XCTAssertGreaterThan(baseline[2], 0)
            XCTAssertGreaterThan(baseline[3], 0)
            XCTAssertGreaterThan(baseline[6], 0)

            padding.wrappedValue = EdgeInsets(13, 9, 21, 15)
            host.settle {
                let next = geometry()
                return next.count == 7 && abs(next[0] - baseline[0] - 13) < 1 && abs(next[1] - baseline[1] - 9) < 1
            }
            let padded = geometry()
            XCTAssertEqual(padded.count, 7)
            guard padded.count == 7 else { return }
            XCTAssertEqual(view.controlFrame, outer, "the canvas still owns its entire allocation")
            XCTAssertEqual(padded[0] - baseline[0], 13, accuracy: 1)
            XCTAssertEqual(padded[1] - baseline[1], 9, accuracy: 1)
            XCTAssertEqual(padded[2] - baseline[2], -34, accuracy: 1)
            XCTAssertEqual(padded[3] - baseline[3], -24, accuracy: 1)
            XCTAssertEqual(padded[4] - baseline[4], 13, accuracy: 1)
            XCTAssertEqual(padded[5] - baseline[5], 9, accuracy: 1)
            XCTAssertEqual(view.measure(width: nil, height: nil).width, ideal.width + 34, accuracy: 1)
            XCTAssertEqual(view.measure(width: nil, height: nil).height, ideal.height + 24, accuracy: 1)
            checkIdentity()

            width.wrappedValue = 180
            host.settle {
                let next = geometry()
                return next.count == 7 && abs(next[2] - padded[2] + 60) < 1
            }
            let resized = geometry()
            XCTAssertEqual(resized.count, 7)
            guard resized.count == 7 else { return }
            XCTAssertEqual(view.controlFrame.width, 180, accuracy: 1)
            XCTAssertEqual(view.controlFrame.height, 112, accuracy: 1)
            XCTAssertEqual(resized[0], padded[0], accuracy: 1)
            XCTAssertEqual(resized[2], padded[2] - 60, accuracy: 1)
            XCTAssertEqual(view.measure(width: 180, height: 112), LayoutSize(width: 180, height: 112))
            checkIdentity()

            view.type("next")
            host.settle { words.wrappedValue == "next" }
            XCTAssertEqual(words.wrappedValue, "next")
            XCTAssertEqual(view.text, "next")
            padding.wrappedValue = nil
            host.settle {
                let next = geometry()
                return next.count == 7 && abs(next[0] - baseline[0]) < 1 && abs(next[1] - baseline[1]) < 1
            }
            let restored = geometry()
            XCTAssertEqual(restored.count, 7)
            guard restored.count == 7 else { return }
            XCTAssertEqual(restored[0], baseline[0], accuracy: 1)
            XCTAssertEqual(restored[1], baseline[1], accuracy: 1)
            XCTAssertEqual(restored[2], baseline[2] - 60, accuracy: 1)
            XCTAssertEqual(restored[3], baseline[3], accuracy: 1)
            XCTAssertEqual(view.text, "next")
            checkIdentity()
        }
    }

    func testStockRectangleTracksItsPaddedOwnersPresentedHeightWithoutASecondAnimation() throws {
        try onUIThread {
            let height = State(wrappedValue: 40.0)
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock) {
                Rectangle().fill(.red)
                    .safeAreaPadding(.vertical, 12)
                    .frame(height: height.wrappedValue)
                    .id("padded-rectangle-owner")
            }
            let child = try XCTUnwrap(host.views(WinUIPathView.self).first)
            let owner = try XCTUnwrap(host.view(id: .manual("padded-rectangle-owner")))
            let placement = try XCTUnwrap(child.placingLayout)
            let handle = child.handle
            var start = 40.0
            for target in [128.0, 40, 128] {
                let began = clock.now
                withAnimation(.eased(200, .linear)) { height.wrappedValue = target }
                host.step()
                for elapsed in [0.0, 16, 50, 100, 150, 200] {
                    clock.now = began + elapsed
                    host.frame()
                    let expected = start + (target - start) * elapsed / 200
                    XCTAssertEqual(owner.laidOutFrame.height, expected, accuracy: 0.001)
                    XCTAssertEqual(child.laidOutFrame.height, owner.laidOutFrame.height - 24, accuracy: 0.001)
                    XCTAssertEqual(child.laidOutFrame.y, 12, accuracy: 0.001)
                    XCTAssertTrue(host.views(WinUIPathView.self).first === child)
                    XCTAssertTrue(child.placingLayout === placement)
                    XCTAssertEqual(child.handle, handle)
                }
                XCTAssertFalse(host.runtime.animator.isMoving)
                start = target
            }
        }
    }

    func testPaddedOwnersPresentedHeightDoesNotTakeAnIndependentlyAuthoredChildHeight() throws {
        try onUIThread {
            let height = State(wrappedValue: 80.0)
            let childHeight = State(wrappedValue: 20.0)
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock) {
                Rectangle().fill(.red)
                    .frame(height: childHeight.wrappedValue)
                    .safeAreaPadding(.vertical, 12)
                    .frame(height: height.wrappedValue)
                    .id("independent-owner")
            }
            let owner = try XCTUnwrap(host.view(id: .manual("independent-owner")))
            let rectangle = try XCTUnwrap(host.views(WinUIPathView.self).first)
            let child = try XCTUnwrap(rectangle.placingLayout)
            let handle = rectangle.handle
            let began = clock.now
            withAnimation(.eased(200, .linear)) { height.wrappedValue = 160 }
            host.step()
            withAnimation(.eased(400, .linear)) { childHeight.wrappedValue = 60 }
            host.step()
            for elapsed in [0.0, 16, 50, 100, 200, 300, 400] {
                clock.now = began + elapsed
                host.frame()
                XCTAssertEqual(owner.laidOutFrame.height, 80 + 80 * min(elapsed / 200, 1), accuracy: 0.001)
                XCTAssertEqual(child.laidOutFrame.height, 20 + 40 * elapsed / 400, accuracy: 0.001)
                XCTAssertEqual(rectangle.laidOutFrame.height, child.laidOutFrame.height, accuracy: 0.001)
                XCTAssertTrue(host.views(WinUIPathView.self).first === rectangle)
                XCTAssertEqual(rectangle.handle, handle)
                if elapsed == 200 { XCTAssertTrue(host.runtime.animator.isMoving) }
            }
            XCTAssertFalse(host.runtime.animator.isMoving)
        }
    }

    func testFocusedEditorKeepsSOUIHeightOwnershipAcrossNativeSizeChangedDelivery() throws {
        try onUIThread {
            let height = State(wrappedValue: 40.0)
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock) {
                TextEditor("Editable text")
                    .safeAreaPadding(.vertical, 12)
                    .frame(height: height.wrappedValue)
                    .id("height-owner")
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let input = try XCTUnwrap(host.view(id: .manual("height-owner")))
            let handle = editor.handle
            let boundary = editor.layoutHandle
            let owner = try XCTUnwrap(editor.placingLayout)
            XCTAssertTrue(swiftomniui_winui_focus(handle, true))
            editor.select(start: 1, length: 3)
            for target in [128.0, 40, 128] {
                let began = clock.now
                withAnimation(.eased(200, .linear)) { height.wrappedValue = target }
                host.step()
                for elapsed in [0.0, 16, 50, 100, 150, 200] {
                    clock.now = began + elapsed
                    host.frame()
                    let ownerHeight = input.laidOutFrame.height
                    XCTAssertEqual(ownerHeight, try XCTUnwrap(input.sourceElement?.number(.height)), accuracy: 0.001)
                    let expected = ownerHeight - 24
                    // SizeChanged runs as XAML delivers layout, outside the
                    // synchronous Arrange call. TextBox must see a finite
                    // Height there, or it launches an independent storyboard.
                    XCTAssertEqual(swiftomniui_winui_editor_allocated_height(editor.handle), expected, accuracy: 0.001)
                    XCTAssertEqual(editor.laidOutFrame.height, expected, accuracy: 0.001)
                    XCTAssertEqual(editor.laidOutFrame.y, 12, accuracy: 0.001)
                    XCTAssertEqual(editor.controlFrame.height, expected, accuracy: 0.001)
                    XCTAssertEqual(editor.controlFrame.y, 0, accuracy: 0.001)
                    XCTAssertTrue(host.views(WinUITextEditorView.self).first === editor)
                    XCTAssertTrue(editor.placingLayout === owner)
                    XCTAssertEqual(editor.handle, handle)
                    XCTAssertEqual(editor.layoutHandle, boundary)
                    XCTAssertEqual(editor.text, "Editable text")
                    XCTAssertTrue(swiftomniui_winui_focused(handle))
                    var facts = [Int32](repeating: -1, count: 9)
                    swiftomniui_winui_field_facts(editor.handle, &facts)
                    XCTAssertEqual(Array(facts[5...6]), [1, 3])
                }
            }
            XCTAssertFalse(host.runtime.animator.isMoving)
        }
    }

    func testReplayedMeasureDoesNotReplaceTheEditorsFinalAllocation() throws {
        try onUIThread {
            let width = State(wrappedValue: 240.0)
            let height = State(wrappedValue: 128.0)
            let host = WinUIRenderer.running(reducesMotion: true) {
                NativeEditorSlot(width: width.wrappedValue, height: height.wrappedValue) {
                    TextEditor("Text")
                }
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let parent = try XCTUnwrap(editor.placingLayout)
            let handle = editor.handle
            let boundary = editor.layoutHandle
            XCTAssertTrue(swiftomniui_winui_focus(handle, true))
            editor.select(start: 1, length: 2)
            for (across, down) in [(220.0, 16.0), (268, 29.021526), (220, 82.93654),
                                   (268, 104), (220, 45.69025), (268, 16)] {
                width.wrappedValue = across
                height.wrappedValue = down
                host.step()
                host.frame()
                let allocated = editor.controlFrame
                XCTAssertEqual(allocated.width, across, accuracy: 0.001)
                XCTAssertEqual(allocated.height, down, accuracy: 0.001)

                // The new rectangle is now selected by the live placing panel.
                // Replay the unrelated earlier proposal without replacing its plan.
                editor.prepareMeasure(width: across - 48, height: 128)
                XCTAssertEqual(editor.controlFrame, allocated)
                XCTAssertEqual(editor.desiredSize, LayoutSize(width: 0, height: 0))
                _ = WinUILayoutView.querySize { editor.measure(width: 40, height: nil) }
                XCTAssertEqual(swiftomniui_winui_editor_allocated_height(handle), down, accuracy: 0.001)
                host.frame()
                XCTAssertEqual(swiftomniui_winui_editor_allocated_height(handle), down, accuracy: 0.001)
                XCTAssertEqual(editor.laidOutFrame.height, down, accuracy: 0.001)
                XCTAssertEqual(editor.laidOutFrame.width, across, accuracy: 0.001)
                XCTAssertEqual(editor.laidOutFrame.x, 7, accuracy: 0.001)
                XCTAssertEqual(editor.laidOutFrame.y, 9, accuracy: 0.001)
                XCTAssertEqual(editor.controlFrame, allocated)
                XCTAssertTrue(host.views(WinUITextEditorView.self).first === editor)
                XCTAssertTrue(editor.placingLayout === parent)
                XCTAssertEqual(editor.handle, handle)
                XCTAssertEqual(editor.layoutHandle, boundary)
                XCTAssertEqual(editor.text, "Text")
                XCTAssertTrue(swiftomniui_winui_focused(handle))
                var facts = [Int32](repeating: -1, count: 9)
                swiftomniui_winui_field_facts(handle, &facts)
                XCTAssertEqual(Array(facts[5...6]), [1, 2])
            }
        }
    }

    func testArithmeticQueriesNeverReplaceTheLiveEditorsPreparedMeasure() throws {
        try onUIThread {
            let growing = State(wrappedValue: false)
            let words = "A long editor line and more words"
            let host = WinUIRenderer.running(reducesMotion: true) {
                NativeEditorSlot(width: 240, height: 104) {
                    TextEditor(words).setValue(TextEditorContract.growsWithText, growing.wrappedValue)
                }
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let owner = try XCTUnwrap(editor.placingLayout)
            let handle = editor.handle
            let boundary = editor.layoutHandle
            XCTAssertTrue(swiftomniui_winui_focus(handle, true))
            editor.select(start: 2, length: 4)
            let box = Rect(0, 0, 240, 104)
            let slot = Rect(7, 9, 240, 104)

            for policy in [false, true] {
                growing.wrappedValue = policy
                host.step()
                host.frame()
                XCTAssertEqual(editor.growsWithText, policy)
                XCTAssertEqual(editor.controlFrame, box)
                XCTAssertEqual(editor.laidOutFrame, slot)
                editor.prepareMeasure(width: 240, height: 104)
                let prepared = editor.desiredSize
                let revision = editor.measurementRevision

                XCTAssertGreaterThan(editor.measure(width: nil, height: 104).width, 0,
                                     "a pure query retains the words' unconstrained ideal width")
                let compact = editor.measure(width: 40, height: nil)
                if policy { XCTAssertGreaterThan(compact.height, 104, "this alternate query is not the live slot") }
                for width in [nil, 40.0, 480, 240] as [Double?] {
                    for height in [nil, 16.0, 128] as [Double?] {
                        _ = WinUILayoutView.querySize { editor.measure(width: width, height: height) }
                        XCTAssertEqual(editor.desiredSize, prepared,
                                       "an arithmetic question must not change XAML's prepared Measure result")
                        XCTAssertEqual(editor.measurementRevision, revision)
                        XCTAssertEqual(editor.controlFrame, box)
                        XCTAssertEqual(swiftomniui_winui_editor_allocated_height(handle), 104)
                    }
                }

                // The retained layout still owns the only committed rectangle;
                // an extra real display pass must not apply a measured alternate.
                host.frame()
                XCTAssertEqual(editor.desiredSize, prepared)
                XCTAssertEqual(editor.measurementRevision, revision)
                XCTAssertEqual(editor.laidOutFrame, slot)
                XCTAssertEqual(editor.controlFrame, box)
                XCTAssertEqual(editor.text, words)
                XCTAssertTrue(host.views(WinUITextEditorView.self).first === editor)
                XCTAssertTrue(editor.placingLayout === owner)
                XCTAssertEqual(editor.handle, handle)
                XCTAssertEqual(editor.layoutHandle, boundary)
                XCTAssertTrue(swiftomniui_winui_focused(handle))
                var facts = [Int32](repeating: -1, count: 9)
                swiftomniui_winui_field_facts(handle, &facts)
                XCTAssertEqual(Array(facts[5...6]), [2, 4])
            }
        }
    }

    func testNewConversationFirstInputKeepsItsExpandedHeightWhileControlsReflow() throws {
        try checkComposerFirstInputReflow()
    }

    func testLiveEditorFollowsTheIntermediateWidthOfItsOwningZStack() throws {
        try checkComposerFirstInputReflow(checkCompleteScene: false)
    }

    private func checkComposerFirstInputReflow(checkCompleteScene: Bool = true) throws {
        try onUIThread {
            let words = State(wrappedValue: "")
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock) {
                ScrollView { Text("New conversation") }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        HStack(alignment: .bottom) {
                            Button("Attach") {}.frame(width: 40, height: 40)
                            ZStack(alignment: .bottom) {
                                TextEditor(words.projectedValue.transaction(.init(animation: .snappy)))
                                    .scrollContentBackground(.hidden)
                                    .background(alignment: .topLeading) {
                                        if words.wrappedValue.isEmpty {
                                            Text("Placeholder for a new conversation").padding(.top, 1).padding(.leading, 4)
                                        }
                                    }
                                    .animation(nil, value: words.wrappedValue.isEmpty)
                                    .safeAreaPadding(.vertical, 12)
                                    .safeAreaPadding(.leading, 12)
                                    .frame(height: 128)
                                    .background {
                                        RoundedRectangle(cornerRadius: 20).fill(Color.white).id("new-fill")
                                    }
                                    .contentShape(RoundedRectangle(cornerRadius: 20))
                                Rectangle().fill(Color.clear).frame(height: 16).offset(y: -120)
                            }.frame(height: 128).id("new-composer")
                            if words.wrappedValue.isEmpty {
                                HStack {
                                    Button("Send") {}.frame(width: 40, height: 40).id("new-send")
                                    Button("Pause") {}.frame(width: 40, height: 40).id("new-pause")
                                }
                            } else {
                                VStack {
                                    Button("Send") {}.frame(width: 40, height: 40).id("new-send")
                                    Button("Pause") {}.frame(width: 40, height: 40).id("new-pause")
                                }
                            }
                        }
                        .transition(.blur.combined(with: .offset(x: 0, y: 128)).animation(.snappy))
                        .padding(16).buttonStyle(.plain).id("new-composer-row")
                    }
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let composer = try XCTUnwrap(host.view(id: .manual("new-composer")))
            let row = try XCTUnwrap(host.view(id: .manual("new-composer-row")))
            let fill = try XCTUnwrap(host.view(id: .manual("new-fill")))
            let emptyWidth = composer.laidOutFrame.width
            let bottom = composer.origin.y + composer.laidOutFrame.height
            let window = try XCTUnwrap(host.window)
            let restore = checkCompleteScene ? try WinUITestHost.raiseForPresentedPixels(window) : nil
            defer { restore?() }
            var sawIntermediateWidth = false
            for text in ["a", "more input", "", "again"] {
                editor.type(text)
                host.step()
                // The native TextBox can hold the words before its deferred TextChanged
                // reaches the binding. Do not advance the layout clock before that edit.
                host.settle { words.wrappedValue == text }
                XCTAssertEqual(words.wrappedValue, text, "the native edit must reach the bound model")
                let began = clock.now
                for elapsed in [0.0, 16, 50, 100, 200, 400, 800, 1600] {
                    clock.now = began + elapsed
                    host.frame()
                    if composer.laidOutFrame.width > emptyWidth + 1 && composer.laidOutFrame.width < emptyWidth + 47 {
                        sawIntermediateWidth = true
                    }
                    XCTAssertEqual(composer.laidOutFrame.height, 128, accuracy: 1)
                    XCTAssertEqual(composer.origin.y + composer.laidOutFrame.height, bottom, accuracy: 1)
                    XCTAssertEqual(editor.laidOutFrame.height, 104, accuracy: 1)
                    XCTAssertEqual(editor.controlFrame.height, 104, accuracy: 1)
                    XCTAssertEqual(swiftomniui_winui_editor_allocated_height(editor.handle), 104, accuracy: 0.001)
                    XCTAssertGreaterThan(editor.laidOutFrame.width, 40)
                    XCTAssertGreaterThan(composer.laidOutFrame.width, 52)
                    let inputFrame = composer.laidOutFrame
                    XCTAssertEqual(fill.committedFrame?.width ?? -1, inputFrame.width, accuracy: 0.001,
                                   "the rounded background must cover this sample's full input allocation")
                    XCTAssertEqual(fill.committedFrame?.height ?? -1, 128, accuracy: 0.001)
                    XCTAssertEqual(fill.laidOutFrame.width, inputFrame.width, accuracy: 0.001)
                    XCTAssertEqual(fill.laidOutFrame.height, inputFrame.height, accuracy: 0.001)
                    XCTAssertEqual(fill.origin.x, composer.origin.x, accuracy: 0.001)
                    XCTAssertEqual(fill.origin.y, composer.origin.y, accuracy: 0.001)
                    XCTAssertTrue(host.view(id: .manual("new-fill")) === fill)
                    XCTAssertEqual(editor.laidOutFrame.width, composer.laidOutFrame.width - 12, accuracy: 1,
                                   "native width must follow the currently allocated composer, including animation samples")
                    XCTAssertEqual(editor.controlFrame.width, editor.laidOutFrame.width, accuracy: 0.001)
                    XCTAssertTrue(host.views(WinUITextEditorView.self).first === editor)
                    XCTAssertEqual(host.views(WinUITextEditorView.self).count, 1)
                    XCTAssertEqual(editor.text, text)
                    for identity in ["new-send", "new-pause"] {
                        let button = try XCTUnwrap(host.view(id: .manual(identity)))
                        XCTAssertEqual(button.laidOutFrame.width, 40, accuracy: 1)
                        XCTAssertEqual(button.laidOutFrame.height, 40, accuracy: 1)
                        XCTAssertGreaterThanOrEqual(button.origin.x, row.origin.x - 1)
                        XCTAssertLessThanOrEqual(button.origin.x + button.laidOutFrame.width,
                                                 row.origin.x + row.laidOutFrame.width + 1)
                        XCTAssertGreaterThanOrEqual(button.origin.y, row.origin.y - 1)
                        XCTAssertLessThanOrEqual(button.origin.y + button.laidOutFrame.height,
                                                 row.origin.y + row.laidOutFrame.height + 1)
                    }
                }
                guard checkCompleteScene else { continue }
                XCTAssertEqual(composer.laidOutFrame.width, emptyWidth + (text.isEmpty ? 0 : 48), accuracy: 1,
                               "the editor must receive the width released by changing two buttons from a row to a column")
                let send = try XCTUnwrap(host.view(id: .manual("new-send")))
                let pause = try XCTUnwrap(host.view(id: .manual("new-pause")))
                XCTAssertEqual(pause.origin.x - send.origin.x, text.isEmpty ? 48 : 0, accuracy: 1)
                XCTAssertEqual(pause.origin.y - send.origin.y, text.isEmpty ? 0 : 48, accuracy: 1)
                XCTAssertEqual(send.origin.x - (composer.origin.x + composer.laidOutFrame.width), 8, accuracy: 1,
                               "a fixed-height composer must close the old controls' horizontal space")
                // The 48 DIP strip released by the old HStack must be painted,
                // rather than merely included in the TextBox's logical frame.
                host.settle {
                    fill.presentedPixels(at: [(composer.laidOutFrame.width - 2, 64)], in: window) == [0xFFFF_FFFF]
                }
                XCTAssertEqual(fill.presentedPixels(at: [(composer.laidOutFrame.width - 2, 64)], in: window), [0xFFFF_FFFF])
            }
            if !checkCompleteScene { XCTAssertTrue(sawIntermediateWidth, "fixture must exercise actual intermediate native width") }
        }
    }

    func testNestedComposerUsesOneHeightThroughExpansionReversalAndEmptyInput() throws {
        try onUIThread {
            let words = State(wrappedValue: "")
            let emptySession = State(wrappedValue: false)
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock) {
                let height = !words.wrappedValue.isEmpty || emptySession.wrappedValue ? 128.0 : 40.0
                return ScrollView { Text("Conversation") }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        HStack(alignment: .bottom) {
                            Button("Attach") {}.frame(width: 40, height: 40)
                            ZStack(alignment: .bottom) {
                                TextEditor(words.projectedValue)
                                    .scrollContentBackground(.hidden)
                                    .background(alignment: .topLeading) {
                                        if emptySession.wrappedValue && words.wrappedValue.isEmpty {
                                            Text("Placeholder").padding(.top, 1).padding(.leading, 4)
                                        }
                                    }
                                    .animation(nil, value: emptySession.wrappedValue && words.wrappedValue.isEmpty)
                                    .safeAreaPadding(.vertical, 12)
                                    .safeAreaPadding(.leading, 12)
                                    .frame(height: height)
                                    .background { RoundedRectangle(cornerRadius: 20).fill(Color.white).id("nested-fill") }
                                    .clipShape(RoundedRectangle(cornerRadius: 20))
                                Rectangle().fill(Color.clear).frame(height: 16).offset(y: -height + 8)
                            }
                            .frame(height: height).id("nested-input")
                            if words.wrappedValue.isEmpty {
                                HStack {
                                    Button("Send") {}.frame(width: 40, height: 40)
                                    Button("Pause") {}.frame(width: 40, height: 40)
                                }
                            } else {
                                VStack {
                                    Button("Send") {}.frame(width: 40, height: 40)
                                    Button("Pause") {}.frame(width: 40, height: 40)
                                }
                            }
                        }.padding(16).buttonStyle(.plain).id("nested-row")
                    }
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let input = try XCTUnwrap(host.view(id: .manual("nested-input")))
            let fill = try XCTUnwrap(host.view(id: .manual("nested-fill")))
            XCTAssertEqual(input.laidOutFrame.height, 40, accuracy: 1)
            XCTAssertEqual(editor.laidOutFrame.height, 16, accuracy: 1)
            let bottom = input.origin.y + input.laidOutFrame.height
            XCTAssertTrue(swiftomniui_winui_focus(editor.handle, true))

            // Reverse the first expansion halfway, then complete both directions.
            for (value, through) in [("a", 100.0), ("", 200), ("again", 200), ("", 200)] {
                let start = input.laidOutFrame.height
                let target = value.isEmpty ? 40.0 : 128.0
                let began = clock.now
                withAnimation(.eased(200, .linear)) { words.wrappedValue = value }
                host.step()
                for elapsed in [0.0, 16, 50, 100, 150, 200] where elapsed <= through {
                    clock.now = began + elapsed
                    host.frame()
                    // A reversal carries velocity and can follow a Hermite
                    // segment. Geometry must follow the presented property,
                    // rather than adding another placement curve to it.
                    let expected = try XCTUnwrap(input.sourceElement?.number(.height))
                    if elapsed == 0 { XCTAssertEqual(expected, start, accuracy: 1) }
                    if elapsed == 200 { XCTAssertEqual(expected, target, accuracy: 1) }
                    XCTAssertEqual(editor.laidOutFrame.height, expected - 24, accuracy: 1,
                                   "the first frame must already have the right native allocation")
                    for _ in 0..<3 {
                        host.layOut()
                        XCTAssertEqual(input.laidOutFrame.height, expected, accuracy: 1)
                        XCTAssertEqual(fill.committedFrame?.height ?? -1, expected, accuracy: 1)
                        XCTAssertEqual(editor.laidOutFrame.height, expected - 24, accuracy: 1,
                                       "the native control must honor the padded slot, including an empty 16 DIP slot")
                        XCTAssertEqual(input.origin.y + input.laidOutFrame.height, bottom, accuracy: 1)
                    }
                    XCTAssertTrue(host.views(WinUITextEditorView.self).first === editor)
                    XCTAssertTrue(swiftomniui_winui_focused(editor.handle))
                }
            }
            XCTAssertFalse(host.runtime.animator.isMoving)
            emptySession.wrappedValue = true
            host.step()
            host.layOut()
            XCTAssertEqual(input.laidOutFrame.height, 128, accuracy: 1,
                           "an empty session keeps its expanded editor even with empty text")
            XCTAssertEqual(editor.laidOutFrame.height, 104, accuracy: 1)
            XCTAssertTrue(host.views(WinUITextEditorView.self).first === editor)
        }
    }

    private struct IntrinsicEditorColumn: Layout {
        typealias Cache = Void
        private var query: ProposedViewSize { ProposedViewSize(width: 200, height: nil) }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> Size {
            subviews.first?.sizeThatFits(query) ?? Size(width: 0, height: 0)
        }

        func placeSubviews(in bounds: Rect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
            guard let editor = subviews.first else { return }
            let ideal = editor.sizeThatFits(query)
            editor.place(at: Point(bounds.x, bounds.y), anchor: .topLeading,
                         proposal: ProposedViewSize(width: 200, height: ideal.height))
        }
    }

    func testOnlyTheGrowingEditorReflowsAnIndependentlyOwnedIntrinsicSlot() throws {
        try onUIThread {
            let words = State(wrappedValue: "one")
            let host = WinUIRenderer.running(reducesMotion: true) {
                HStack {
                    IntrinsicEditorColumn { TextEditor(words.projectedValue).setValue(TextEditorContract.growsWithText, true) }
                    IntrinsicEditorColumn { TextEditor(words.projectedValue).setValue(TextEditorContract.growsWithText, false) }
                }
            }
            let originals = host.views(WinUITextEditorView.self)
            let growing = try XCTUnwrap(originals.first)
            let fixed = try XCTUnwrap(originals.last)
            let growingOwner = try XCTUnwrap(growing.placingLayout)
            let fixedOwner = try XCTUnwrap(fixed.placingLayout)
            XCTAssertFalse(growingOwner === fixedOwner)
            XCTAssertFalse(growing === fixed)
            XCTAssertTrue(growing.growsWithText)
            XCTAssertFalse(fixed.growsWithText)
            let native = originals.map(\.handle)
            let boundaries = originals.map(\.presentationHandle)
            XCTAssertTrue(swiftomniui_winui_focus(fixed.handle, true))
            host.settle { swiftomniui_winui_focused(fixed.handle) }
            let start = originals.map { $0.controlFrame.height }
            XCTAssertGreaterThan(start[0], 0)
            XCTAssertEqual(start[1], start[0], accuracy: 0.01)
            let initialRevision = growing.measurementRevision

            var previousHeight = start[0]
            for text in ["one\ntwo", "one\ntwo\nthree", "one"] {
                words.wrappedValue = text
                host.settle { originals.allSatisfy { $0.text == text } }
                host.frame()
                fixed.select(start: 1, length: 2)
                let current = host.views(WinUITextEditorView.self)
                XCTAssertEqual(current.count, 2)
                XCTAssertTrue(current.first === growing)
                XCTAssertTrue(current.last === fixed)
                XCTAssertTrue(growing.placingLayout === growingOwner)
                XCTAssertTrue(fixed.placingLayout === fixedOwner)
                XCTAssertEqual(current.map(\.handle), native)
                XCTAssertEqual(current.map(\.presentationHandle), boundaries)
                for editor in originals {
                    XCTAssertEqual(editor.text, text)
                    XCTAssertEqual(editor.controlFrame.width, 200, accuracy: 0.01)
                    XCTAssertEqual(editor.controlFrame.height, editor.laidOutFrame.height, accuracy: 0.01)
                }
                let lineCount = Double(text.split(separator: "\n").count)
                if lineCount == 1 {
                    XCTAssertEqual(growing.controlFrame.height, start[0], accuracy: 0.01)
                } else {
                    // WinUI rounds the full block, not the rounded first line multiplied by its count.
                    XCTAssertGreaterThan(growing.controlFrame.height - previousHeight, start[0] * 0.8)
                }
                previousHeight = growing.controlFrame.height
                XCTAssertEqual(previousHeight, growing.measure(width: 200, height: nil).height, accuracy: 0.01)
                var textGeometry = [Double](repeating: 0, count: 7)
                XCTAssertTrue(swiftomniui_winui_editor_text_geometry(growing.handle, &textGeometry))
                XCTAssertGreaterThan(textGeometry[6], 0, "the native editor still displays its words")
                XCTAssertEqual(fixed.controlFrame.height, start[1], accuracy: 0.01)
                XCTAssertTrue(swiftomniui_winui_focused(fixed.handle))
                var facts = [Int32](repeating: -1, count: 9)
                swiftomniui_winui_field_facts(fixed.handle, &facts)
                XCTAssertEqual(Array(facts[5...6]), [1, 2])
            }
            XCTAssertGreaterThan(growing.measurementRevision, initialRevision)
        }
    }

    private struct NativeEditorSlot: Layout {
        typealias Cache = Void
        let width: Double
        let height: Double

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> Size {
            let offered = ProposedViewSize(width: width, height: height)
            let room = subviews.first?.sizeThatFits(offered) ?? Size(width: 0, height: 0)
            return Size(width: room.width + 20, height: room.height + 21)
        }

        func placeSubviews(in bounds: Rect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
            subviews.first?.place(at: Point(bounds.x + 7, bounds.y + 9), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: width, height: height))
        }
    }

    func testNativeEditorHonorsShortAllocationsWithoutStockTextBoxChrome() throws {
        try onUIThread {
            let words = State(wrappedValue: "")
            let width = State(wrappedValue: 240.0)
            let height = State(wrappedValue: 128.0)
            let host = WinUIRenderer.running(reducesMotion: true) {
                VStack {
                    NativeEditorSlot(width: width.wrappedValue, height: height.wrappedValue) {
                        TextEditor(words.projectedValue)
                    }
                    Button("Other focus target")
                }
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let other = try XCTUnwrap(host.views(WinUIButtonView.self).first)
            let parent = try XCTUnwrap(editor.placingLayout)
            let editorHandle = editor.handle
            let viewportHandle = editor.presentationHandle
            XCTAssertNotEqual(editorHandle, viewportHandle)
            XCTAssertEqual(editor.controlFrame.width, 240, accuracy: 0.01)
            XCTAssertEqual(editor.controlFrame.height, 128, accuracy: 0.01)

            // The still-mounted parent selects the slot. A direct Arrange on its child would leave
            // the owner's plan at 240 x 128 and bypass the deferred native TextBox allocation batch.
            for focused in [false, true, false] {
                XCTAssertTrue(swiftomniui_winui_focus(focused ? editorHandle : other.handle, true))
                for text in ["", "Text\nSecond line", ""] {
                    words.wrappedValue = text
                    host.settle { editor.text == text }
                    XCTAssertEqual(editor.text, text)
                    let selection: [Int32] = text.isEmpty ? [0, 0] : [1, 3]
                    editor.select(start: Int(selection[0]), length: Int(selection[1]))
                    for short in [16.0, 40, 104, 128, 16] {
                        width.wrappedValue = 220
                        height.wrappedValue = short
                        host.settle {
                            editor.laidOutFrame == Rect(7, 9, 220, short) &&
                            editor.controlFrame == Rect(0, 0, 220, short)
                        }
                        XCTAssertLessThanOrEqual(editor.desiredSize.height, short)
                        XCTAssertEqual(editor.laidOutFrame, Rect(7, 9, 220, short))
                        XCTAssertEqual(editor.controlFrame, Rect(0, 0, 220, short))
                        XCTAssertEqual(swiftomniui_winui_editor_allocated_height(editorHandle), short, accuracy: 0.01)
                        XCTAssertEqual(swiftomniui_winui_focused(editorHandle), focused)
                        XCTAssertEqual(editor.text, text)
                        XCTAssertEqual(words.wrappedValue, text)
                        for fact in ["borderThickness", "padding"] {
                            XCTAssertEqual(WinUIStrings.read { swiftomniui_winui_read(editorHandle, fact, $0, $1) }, "0,0,0,0")
                        }
                        var facts = [Int32](repeating: -1, count: 9)
                        swiftomniui_winui_field_facts(editorHandle, &facts)
                        XCTAssertEqual(Array(facts[5...6]), selection, "keeps the native caret and selection")
                        XCTAssertTrue(editor.placingLayout === parent)
                        XCTAssertTrue(host.views(WinUITextEditorView.self).first === editor)
                        XCTAssertEqual(editor.handle, editorHandle)
                        XCTAssertEqual(editor.presentationHandle, viewportHandle)
                    }
                }
            }
        }
    }

    func testComposerIntermediateFramesShareOneHeightAndBottomEdge() throws {
        try onUIThread {
            let words = State(wrappedValue: "")
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock) {
                ScrollView { Text("Conversation") }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        HStack(alignment: .bottom) {
                            Button("Attach") {}.frame(width: 40, height: 40)
                            TextEditor(words.projectedValue)
                                .scrollContentBackground(.hidden)
                                .frame(height: words.wrappedValue.isEmpty ? 40 : 128)
                                .background { RoundedRectangle(cornerRadius: 20).fill(Color.white).id("fill") }
                                .id("input")
                            if words.wrappedValue.isEmpty {
                                HStack {
                                    Button("Send") {}.frame(width: 40, height: 40)
                                    Button("Pause") {}.frame(width: 40, height: 40)
                                }
                            } else {
                                VStack {
                                    Button("Send") {}.frame(width: 40, height: 40)
                                    Button("Pause") {}.frame(width: 40, height: 40)
                                }
                            }
                        }.padding(16).buttonStyle(.plain)
                    }
            }
            let input = try XCTUnwrap(host.view(id: .manual("input")))
            let nativeEditor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let bottom = input.origin.y + input.laidOutFrame.height
            let began = clock.now
            withAnimation(.eased(200, .linear)) { words.wrappedValue = "a" }
            host.step()
            for elapsed in [0.0, 16, 32, 50, 100, 150, 200] {
                clock.now = began + elapsed
                host.frame()
                let expected = 40 + 88 * elapsed / 200
                let fill = try XCTUnwrap(host.view(id: .manual("fill")))
                XCTAssertEqual(input.laidOutFrame.height, expected, accuracy: 1)
                XCTAssertEqual(fill.laidOutFrame.height, expected, accuracy: 1)
                XCTAssertEqual(fill.committedFrame?.height ?? -1, expected, accuracy: 1)
                XCTAssertEqual(input.origin.y + input.laidOutFrame.height, bottom, accuracy: 1)
                XCTAssertTrue(host.views(WinUITextEditorView.self).first === nativeEditor)
                if elapsed == 50 {
                    // A content patch between geometry frames must not acquire
                    // another layout animation or restart the height channel.
                    words.wrappedValue = "additional content while expanding"
                    host.step()
                    host.layOut()
                    XCTAssertEqual(input.laidOutFrame.height, expected, accuracy: 1,
                                   "the content patch itself must not introduce an intermediate jump")
                    XCTAssertEqual(input.origin.y + input.laidOutFrame.height, bottom, accuracy: 1)
                }
            }
            XCTAssertFalse(host.runtime.animator.isMoving)
        }
    }

    func testScrollingEditorAsksForOneNativeLineWithoutAnAllocatedHeight() {
        onUIThread {
            let editor = WinUITextEditorView()
            let empty = editor.measure(width: 180, height: nil)
            editor.setText(Array(repeating: "中文 and words", count: 30).joined(separator: "\n"))
            let full = editor.measure(width: 180, height: nil)
            XCTAssertGreaterThan(empty.height, 0)
            XCTAssertEqual(full.height, empty.height, accuracy: 1,
                           "a scrolling editor's contents do not choose its intrinsic height")

            editor.setFont(size: 36, attributes: nil, family: nil)
            let large = editor.measure(width: 180, height: nil)
            XCTAssertGreaterThan(large.height, empty.height,
                                 "the minimum comes from the native font, not a fixed DIP constant")
            XCTAssertEqual(editor.measure(width: 180, height: .infinity).height, large.height, accuracy: 1)
        }
    }

    func testFiniteEditorHeightSurvivesAlternatingIntrinsicQueries() {
        onUIThread {
            let editor = WinUITextEditorView()
            editor.setText(Array(repeating: "A line of text", count: 30).joined(separator: "\n"))
            let intrinsic = editor.measure(width: 220, height: nil)
            for height in [40.0, 128, 72, 128, 40] {
                let allocated = editor.measure(width: 220, height: height)
                XCTAssertEqual(allocated.height, height, accuracy: 1,
                               "the finite proposal must reach XAML unchanged")
                XCTAssertEqual(editor.measure(width: 220, height: nil).height, intrinsic.height, accuracy: 1)
                editor.growsWithText = true
                XCTAssertEqual(editor.measure(width: 220, height: height).height, allocated.height, accuracy: 1)
                editor.growsWithText = false
            }
            editor.growsWithText = true
            XCTAssertGreaterThan(editor.measure(width: 220, height: nil).height, intrinsic.height)
        }
    }

    func testExplicitZeroHeightIsAnAllocationRatherThanAnIntrinsicQuery() {
        onUIThread {
            let editor = WinUITextEditorView()
            editor.setText("First\nSecond\nThird")
            for growing in [false, true] {
                editor.growsWithText = growing
                XCTAssertEqual(editor.measure(width: 220, height: 0).height, 0)
                XCTAssertGreaterThan(editor.measure(width: 220, height: nil).height, 0)
                XCTAssertEqual(editor.measure(width: 220, height: 0).height, 0)
            }
        }
    }

    func testChangingTheRenderedFontInvalidatesEditorSizeAnswers() throws {
        try onUIThread {
            let fontSize = State(wrappedValue: 14.0)
            let host = WinUIRenderer.running {
                TextEditor("First\nSecond")
                    .font(.system(size: fontSize.wrappedValue))
                    .frame(width: 220, height: 128)
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let compact = WinUILayoutView.querySize { editor.measure(width: 220, height: nil) }
            let revision = editor.measurementRevision
            fontSize.wrappedValue = 36
            host.settle { editor.wordsStyle.size == 36 }
            XCTAssertGreaterThan(editor.measurementRevision, revision)
            let enlarged = WinUILayoutView.querySize { editor.measure(width: 220, height: nil) }
            XCTAssertGreaterThan(enlarged.height, compact.height)
            XCTAssertTrue(host.views(WinUITextEditorView.self).first === editor)
        }
    }

    func testReadingTheNativeLineDoesNotChangeTextSelectionOrFocus() throws {
        try onUIThread {
            let words = State(wrappedValue: "中文\nsecond line")
            let host = WinUIRenderer.running {
                TextEditor(words.projectedValue).frame(width: 240, height: 128)
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            XCTAssertTrue(swiftomniui_winui_focus(editor.handle, true))
            editor.select(start: 1, length: 3)
            for _ in 0..<4 {
                var lineHeight = Double.nan
                XCTAssertTrue(swiftomniui_winui_editor_intrinsic_height(editor.handle, &lineHeight))
                XCTAssertGreaterThan(lineHeight, 0)
                _ = editor.measure(width: 240, height: nil)
                editor.prepareMeasure(width: 240, height: 128)
                XCTAssertEqual(editor.text, words.wrappedValue)
                XCTAssertTrue(swiftomniui_winui_focused(editor.handle))
                var facts = [Int32](repeating: -1, count: 9)
                swiftomniui_winui_field_facts(editor.handle, &facts)
                XCTAssertEqual(Array(facts[5...6]), [1, 3])
            }
        }
    }

    func testComposerHeightAndControlOrientationChangesKeepTheNativeEditor() throws {
        try onUIThread {
            let words = State(wrappedValue: "")
            let sidebar = State(wrappedValue: true)
            let clock = TestClock()
            let motion = Animation.eased(200, .linear)
            let host = WinUIRenderer.running(clock: clock, room: WinUITestHost.wideRoom) {
                NavigationSplitView(sidebar.projectedValue) {
                    Text("Sidebar")
                } detail: {
                    ScrollView { Text("Conversation") }
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            HStack(alignment: .bottom) {
                                if words.wrappedValue.isEmpty {
                                    HStack {
                                        Button {} label: { Text("A").frame(width: 40, height: 40) }.id("attach-horizontal")
                                        Button {} label: { Text("V").frame(width: 40, height: 40) }
                                    }
                                } else {
                                    VStack {
                                        Button {} label: { Text("A").frame(width: 40, height: 40) }.id("attach-vertical")
                                        Button {} label: { Text("V").frame(width: 40, height: 40) }
                                    }
                                }
                                TextEditor(words.projectedValue.transaction(.init(animation: motion)))
                                    .frame(height: words.wrappedValue.isEmpty ? 40 : 128)
                                    .id("composer")
                                if words.wrappedValue.isEmpty {
                                    HStack {
                                        Button {} label: { Text("S").frame(width: 40, height: 40) }.id("send-horizontal")
                                        Button {} label: { Text("P").frame(width: 40, height: 40) }
                                    }
                                } else {
                                    VStack {
                                        Button {} label: { Text("S").frame(width: 40, height: 40) }.id("send-vertical")
                                        Button {} label: { Text("P").frame(width: 40, height: 40) }
                                    }
                                }
                            }.padding(16).buttonStyle(.plain).id("composer-row")
                        }
                }
            }
            for _ in 0..<8 { host.step(); host.frame() }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            XCTAssertTrue(swiftomniui_winui_focus(editor.handle, true))

            for value in ["中", "中文\nsecond", "", "another input", ""] {
                editor.type(value)
                host.step()
                let began = clock.now
                // The branch has been mounted, but XAML delivers Loaded
                // through its dispatcher. Deliver it at the current test
                // time before sampling the independently advanced frames.
                host.step()
                for elapsed in [0.0, 16, 33, 50, 100, 150, 200] {
                    clock.now = began + elapsed
                    host.frame()
                    XCTAssertTrue(host.views(WinUITextEditorView.self).first === editor)
                    XCTAssertTrue(swiftomniui_winui_focused(editor.handle))
                    XCTAssertEqual(editor.text, value)
                    let composer = try XCTUnwrap(host.view(id: .manual("composer-row")))
                    let orientation = value.isEmpty ? "horizontal" : "vertical"
                    for name in ["attach", "send"] {
                        let control = try XCTUnwrap(host.view(id: .manual("\(name)-\(orientation)")) as? WinUIButtonView)
                        XCTAssertTrue(control.isAttached)
                        XCTAssertEqual(control.laidOutFrame.width, 40, accuracy: 1)
                        XCTAssertEqual(control.laidOutFrame.height, 40, accuracy: 1)
                        if elapsed == 200 {
                            XCTAssertTrue(swiftomniui_winui_reaches(control.presentationHandle, 20, 20))
                        }
                        XCTAssertGreaterThanOrEqual(control.origin.x, composer.origin.x - 1)
                        XCTAssertLessThanOrEqual(control.origin.x + control.laidOutFrame.width,
                                                 composer.origin.x + composer.laidOutFrame.width + 1)
                        XCTAssertGreaterThanOrEqual(control.origin.y, composer.origin.y - 1)
                        XCTAssertLessThanOrEqual(control.origin.y + control.laidOutFrame.height,
                                                 composer.origin.y + composer.laidOutFrame.height + 1)
                    }
                    XCTAssertGreaterThan(editor.laidOutFrame.width, 0)
                    XCTAssertGreaterThanOrEqual(editor.origin.x, composer.origin.x - 1)
                    XCTAssertLessThanOrEqual(editor.origin.x + editor.laidOutFrame.width,
                                             composer.origin.x + composer.laidOutFrame.width + 1)
                }
                XCTAssertEqual(editor.laidOutFrame.height, value.isEmpty ? 40 : 128, accuracy: 1)
                sidebar.wrappedValue.toggle()
                for _ in 0..<8 { host.step(); host.frame() }
                XCTAssertTrue(host.views(WinUITextEditorView.self).first === editor)
                XCTAssertTrue(swiftomniui_winui_focused(editor.handle))
            }
        }
    }

    func testTypingAndReversingAnExpansionKeepsTheEditorSelectionAndLocalBounds() throws {
        try onUIThread {
            let words = State(wrappedValue: "")
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock) {
                HStack(alignment: .bottom) {
                    Button {} label: { Text("A").frame(width: 40, height: 40) }
                    TextEditor(words.projectedValue)
                        .frame(height: words.wrappedValue.isEmpty ? 40 : 128)
                        .animation(.linear(duration: 0.2))
                        .id("input")
                    Button {} label: { Text("S").frame(width: 40, height: 40) }
                }.buttonStyle(.plain).frame(width: 480).id("row")
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let identity = editor.handle
            XCTAssertTrue(swiftomniui_winui_focus(identity, true))
            for (time, value) in [(0.0, "a"), (33, "a second edit"), (50, ""), (66, "resumed")] {
                clock.now = time
                editor.type(value)
                host.step()
                editor.select(start: 0, length: value.isEmpty ? 0 : 1)
                host.frame()
                let row = try XCTUnwrap(host.view(id: .manual("row")))
                XCTAssertEqual(editor.handle, identity)
                XCTAssertTrue(swiftomniui_winui_focused(identity))
                XCTAssertEqual(editor.text, value)
                XCTAssertGreaterThan(editor.laidOutFrame.width, 0)
                XCTAssertGreaterThanOrEqual(editor.origin.x, row.origin.x - 1)
                XCTAssertLessThanOrEqual(editor.origin.x + editor.laidOutFrame.width,
                                         row.origin.x + row.laidOutFrame.width + 1)
                var facts = [Int32](repeating: -1, count: 9)
                swiftomniui_winui_field_facts(identity, &facts)
                XCTAssertEqual(Array(facts[5...6]), [0, value.isEmpty ? 0 : 1])
            }
            clock.now = 266
            host.frame()
            XCTAssertEqual(editor.laidOutFrame.height, 128, accuracy: 1)
        }
    }

    @Observable
    final class ComposerSession {
        var sendToAIText: String = ""
        var recordID: String? = "r1"
    }

    private struct EquatableComposerEditor: View, Equatable {
        nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.comparisonText == rhs.comparisonText && lhs.isActionEmpty == rhs.isActionEmpty
        }

        @Binding var text: String
        let isActionEmpty: Bool
        private let comparisonText: String
        @State private var textEditorHeight: Double = 128
        @State private var dragStartHeight: Double?
        @State private var title: String = "Placeholder"

        init(text: Binding<String>, isActionEmpty: Bool) {
            self._text = text
            self.isActionEmpty = isActionEmpty
            self.comparisonText = text.wrappedValue
        }

        var body: some View {
            let currentHeight = !text.isEmpty || isActionEmpty ? textEditorHeight : 40
            ZStack(alignment: .bottom) {
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .background(alignment: .topLeading) {
                        if isActionEmpty && text.isEmpty {
                            Text(title).padding(.top, 1).padding(.leading, 4)
                        }
                    }
                    .animation(nil, value: isActionEmpty && text.isEmpty)
                    .safeAreaPadding(.vertical, 12)
                    .safeAreaPadding(.leading, 12)
                    .frame(height: currentHeight)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
                    .contentShape(RoundedRectangle(cornerRadius: 20))
                    .onAppear {
                        title = "Subtitle"
                    }
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .frame(height: 16)
                    .offset(y: -currentHeight + 8)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let start = dragStartHeight ?? currentHeight
                                dragStartHeight = start
                                withAnimation(.default.speed(3)) {
                                    textEditorHeight = min(max(start - value.translation.height, 128), 360)
                                }
                            }
                            .onEnded { _ in dragStartHeight = nil }
                    )
            }
            .frame(height: currentHeight)
            .onAppear {}
            .onChange(of: textEditorHeight) { _, _ in }
            .id("equatable-composer")
        }
    }

    private struct ComposerParent: View {
        @Environment(ComposerSession.self) var session
        @Binding var onDrop: Bool
        @State private var draftCount = 0

        var body: some View {
            @Bindable var session = session
            VStack {
                HStack(alignment: .bottom) {
                    Button("A") {}.frame(width: 40, height: 40)
                    EquatableComposerEditor(
                        text: $session.sendToAIText.transaction(.init(animation: .snappy)),
                        isActionEmpty: session.recordID == nil
                    ).equatable()
                    Button("S") {}.frame(width: 40, height: 40)
                }
                .opacity(onDrop ? 0.000001 : 1)
            }
            .overlay(alignment: .bottom) {
                if onDrop {
                    Text("Drop").frame(height: 128).frame(maxWidth: .infinity)
                }
            }
            .animation(nil, value: onDrop)
            .padding(16)
            .task(id: session.sendToAIText) {
                draftCount += 1
            }
        }
    }

    private struct AgentDetailContainer: View {
        @State var session: ComposerSession
        @State var onDrop = false

        init(session: ComposerSession) {
            self._session = State(wrappedValue: session)
        }

        var body: some View {
            VStack {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(0..<10, id: \.self) { index in
                            Text("Message \(index)")
                        }
                    }
                    .padding(16)
                }
            }
            .safeAreaInset(edge: .bottom) {
                EmptyView()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ComposerParent(onDrop: $onDrop)
            }
            .hiddenSafeBarBackground(true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar {
                ToolbarItem {
                    Button("Info") {}
                }
            }
            .environment(session)
        }
    }

    func testEquatableObservableComposerResizesWhenTypingAndClearing() throws {
        try onUIThread {
            let session = ComposerSession()
            let sidebar = State(wrappedValue: true)
            let path = State(wrappedValue: [String]())
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                NavigationSplitView(sidebar.projectedValue) {
                    Text("Sidebar")
                        .navigationSplitViewColumnWidth(min: 256, ideal: 256, max: 640)
                } detail: {
                    NavigationStack(path: path.projectedValue) {
                        Text("Root")
                    }
                    .navigationDestination(for: String.self) { _ in
                        Group {
                            AgentDetailContainer(session: session)
                        }
                        .background(Color.white)
                    }
                }
                .frame(minWidth: 640, minHeight: 320)
            }
            WinUIDoorbell.install()
            path.wrappedValue = ["conv"]
            host.settle { !host.views(WinUITextEditorView.self).isEmpty }
            for _ in 0..<20 { WinUITestHost.pump(0.016) }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let composer = try XCTUnwrap(host.view(id: .manual("equatable-composer")))
            XCTAssertEqual(composer.laidOutFrame.height, 40, accuracy: 1, "initial empty composer height")

            XCTAssertTrue(swiftomniui_winui_focus(editor.handle, true))
            for partial in ["n", "ni", "ni'd", "你的想法"] {
                editor.type(partial)
                WinUITestHost.pump(0.03)
            }
            for _ in 0..<80 {
                WinUITestHost.pump(0.016)
                if abs(composer.laidOutFrame.height - 128) <= 1 && !host.runtime.animator.isMoving { break }
            }
            XCTAssertEqual(session.sendToAIText, "你的想法")
            XCTAssertEqual(composer.sourceElement?.number(.height) ?? -1, 128, accuracy: 1, "model height after typing")
            XCTAssertEqual(composer.laidOutFrame.height, 128, accuracy: 1, "laidOut height after typing")
            XCTAssertEqual(editor.laidOutFrame.height, 104, accuracy: 1, "editor height after typing")

            editor.type("")
            for _ in 0..<80 {
                WinUITestHost.pump(0.016)
                if abs(composer.laidOutFrame.height - 40) <= 1 && !host.runtime.animator.isMoving { break }
            }
            XCTAssertEqual(session.sendToAIText, "")
            XCTAssertEqual(composer.sourceElement?.number(.height) ?? -1, 40, accuracy: 1, "model height after clearing")
            XCTAssertEqual(composer.laidOutFrame.height, 40, accuracy: 1, "laidOut height after clearing")
            XCTAssertEqual(editor.laidOutFrame.height, 16, accuracy: 1, "editor height after clearing")
        }
    }
}
