//
//  WinUIPickerModelDeletionTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/24.
//

import CSwiftOmniUIWinUI
import Foundation
import JsonData
import SwiftOmniUIJsonData
import SwiftOmniUIConformance
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

@Model
private final class PickerModel {
    var id: UUID
    var name: String
    init(name: String) { id = UUID(); self.name = name }
}

private struct PickerModelSettings: View {
    @Query(sort: [SortDescriptor<PickerModel>(\.name)], animation: .snappy) private var models: [PickerModel]
    @Environment(\.modelContext) private var context
    @Binding var selected: String

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack {
                    VStack {
                        ForEach(0..<15) { expert in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Expert \(expert)").font(.headline)
                                    Text("用于规划与构思未来愿景、架构及核心逻辑。")
                                        .font(.subheadline)
                                }
                                Spacer()
                                Picker("", selection: $selected) {
                                    ForEach(models) { model in Text(model.name).tag(model.id.uuidString) }
                                }.labelsHidden()
                            }.frame(height: 40).frame(maxWidth: .infinity)
                        }
                    }
                    VStack(spacing: 4) {
                        ForEach(Array(models.enumerated()), id: \.element) { index, model in
                            if index != 0 { Divider() }
                            HStack {
                                NavigationLink {
                                    Text(model.name)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(model.name).bold()
                                            Text("Model / Responses").font(.footnote)
                                        }
                                        Text("https://example.invalid/v1").font(.footnote)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                        .frame(height: 40)
                                }
                                Button("Delete") {
                                    withAnimation(.snappy) { context.delete(model) }
                                    try? context.save()
                                }.id("delete-\(model.name)")
                            }.frame(height: 40).frame(maxWidth: .infinity)
                                .transition(.blur.combined(with: .scale(scale: 0.8, anchor: .top)).animation(.snappy.speed(2)))
                        }
                    }.padding(.vertical, 8).padding(.horizontal, 16)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .buttonStyle(.plain)
                }.padding(16)
            }
        }
    }
}

private struct QueryRecordList: View {
    @Query(sort: [SortDescriptor<PickerModel>(\.name)], animation: .eased(200, .linear)) private var records: [PickerModel]

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(records) { record in
                    Button {} label: { Text(record.name).frame(height: 40) }.buttonStyle(.plain)
                }
                .transition(.blur.combined(with: .offset(y: -48)))
            }
            .frame(maxWidth: .infinity)
            .padding(.all, 8)
        }
    }
}

final class WinUIPickerModelDeletionTests: XCTestCase {
    func testQueryDeletionMovesVisibleLazyRecordsWithoutAnExplicitWriteAnimation() throws {
        try onUIThread {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SOUI-records-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let container = try ModelContainer(for: Schema([PickerModel.self]),
                                               configurations: [ModelConfiguration(url: directory.appendingPathComponent("records.sqlite"))])
            let context = container.mainContext
            let first = PickerModel(name: "A")
            context.insert(first)
            for index in 0..<20 { context.insert(PickerModel(name: "B\(index)")) }
            try context.save()
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock, room: LayoutSize(width: 320, height: 300)) {
                QueryRecordList().modelContainer(container)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            XCTAssertEqual(lazy.cells.orderedIdentities.count, 21)
            let firstID = lazy.cells.orderedIdentities[0]
            let secondID = lazy.cells.orderedIdentities[1]
            let second = try XCTUnwrap(lazy.mounted[secondID]?.view)
            let before = second.placedFrame.y
            XCTAssertGreaterThan(before, 0)
            context.delete(first)
            try context.save()
            for _ in 0..<100 where lazy.cells.orderedIdentities.count != 20 {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
                host.step(); host.frame()
            }
            for _ in 0..<8 { host.step(); host.frame() }
            XCTAssertEqual(lazy.cells.orderedIdentities.first, secondID)
            XCTAssertTrue(lazy.mounted[secondID]?.view === second)
            clock.now = 100
            for _ in 0..<4 { host.frame(); host.step() }
            XCTAssertEqual(second.placedFrame.y, before / 2, accuracy: 1)
            let departing = try XCTUnwrap(lazy.mounted[firstID]?.view)
            XCTAssertEqual(departing.drawing.translationY, -24, accuracy: 2)
            clock.now = 200
            for _ in 0..<8 { host.frame(); host.step() }
            XCTAssertEqual(second.placedFrame.y, 0, accuracy: 1)
            XCTAssertNil(lazy.mounted[firstID])
        }
    }

    func testCopyingAndDeletingModelsWhileSettingsRowsAnimate() throws {
        try onUIThread {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SOUI-picker-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let container = try ModelContainer(for: Schema([PickerModel.self]),
                                               configurations: [ModelConfiguration(url: directory.appendingPathComponent("models.sqlite"))])
            let context = container.mainContext
            let original = PickerModel(name: "A selected model for every expert / 所有专家使用的模型")
            context.insert(original)
            for index in 0..<14 { context.insert(PickerModel(name: "Model \(index)")) }
            try context.save()
            let selected = State(wrappedValue: original.id.uuidString)
            let host = WinUIRenderer.running(room: LayoutSize(width: 790, height: 850)) {
                PickerModelSettings(selected: selected.projectedValue).modelContainer(container)
            }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            for _ in 0..<8 { host.step() }
            scroll.scroller.move(to: Point(0, scroll.scroller.standing.reach.y))
            for turn in 0..<12 {
                let copy = PickerModel(name: "Copy \(turn) " + String(repeating: "model name 中文 ", count: turn % 3 + 1))
                withAnimation(.snappy) { context.insert(copy) }
                try context.save()
                for _ in 0..<12 {
                    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
                    host.step()
                    host.frame()
                }
                XCTAssertNotNil(host.view(id: .manual("delete-\(copy.name)")),
                                "the query update must actually insert the copied model's native row")
                let removed = turn == 0 ? original : copy
                let removedID = "delete-\(removed.name)"
                withAnimation(.snappy) { context.delete(removed) }
                try context.save()
                for _ in 0..<18 {
                    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
                    host.step()
                    host.frame()
                }
                XCTAssertNil(host.view(id: .manual(removedID)),
                             "the deleted row must finish its removal transition")
            }
            XCTAssertEqual(try context.fetch(FetchDescriptor<PickerModel>()).count, 15)
        }
    }

    func testDeletingThePersistedModelSelectedByExpertPickers() throws {
        try onUIThread {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SOUI-picker-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let container = try ModelContainer(for: Schema([PickerModel.self]),
                                               configurations: [ModelConfiguration(url: directory.appendingPathComponent("models.sqlite"))])
            let alpha = PickerModel(name: "Alpha"), beta = PickerModel(name: "Beta — a long model name / 模型名称，用于专家配置")
            container.mainContext.insert(alpha)
            container.mainContext.insert(beta)
            try container.mainContext.save()
            let selected = State(wrappedValue: beta.id.uuidString)
            let deletedID = selected.wrappedValue
            let host = WinUIRenderer.running(room: LayoutSize(width: 800, height: 900)) {
                PickerModelSettings(selected: selected.projectedValue).modelContainer(container)
            }
            let deleteID = "delete-\(beta.name)"
            host.settle { host.view(id: .manual(deleteID)) != nil }
            let delete = try XCTUnwrap(host.view(id: .manual(deleteID)) as? WinUIButtonView)
            delete.invoke()
            XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<PickerModel>()).map(\.name), ["Alpha"])
            for _ in 0..<60 {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
                host.step()
                host.layOut()
                if host.views(WinUIPickerView.self).allSatisfy({ $0.chosen == -1 }) { break }
            }
            XCTAssertEqual(selected.wrappedValue, deletedID)
            let pickers = host.views(WinUIPickerView.self)
            XCTAssertEqual(pickers.count, 15)
            for picker in pickers {
                XCTAssertEqual(picker.chosen, -1)
                XCTAssertEqual(WinUIStrings.read { swiftomniui_winui_read(picker.handle, "displayedText", $0, $1) }, "")
            }
        }
    }

    func testDeletingOneSettingsRowDoesNotBlurSurvivingSiblings() throws {
        try onUIThread {
            let names = State(wrappedValue: ["Codex", "Codex 3", "Gemini", "TokenDance", "d fd"])
            let host = WinUIRenderer.running(room: LayoutSize(width: 520, height: 640)) {
                ScrollView {
                    LazyVStack {
                        Text("管理模型及账户")
                        VStack(spacing: 4) {
                            ForEach(names.wrappedValue, id: \.self) { name in
                                Text(name)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .frame(height: 40)
                                    .transition(.blur.combined(with: .scale(scale: 0.8, anchor: .top)).animation(.snappy.speed(2)))
                            }
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 16)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        Text("变更快照")
                    }
                    .padding(16)
                }
            }
            let window = try XCTUnwrap(host.window)
            let restore = try WinUITestHost.raiseForPresentedPixels(window)
            defer { restore() }
            for _ in 0..<10 { host.step(); host.frame() }

            @MainActor func edgeEnergy(_ label: WinUILabelView) -> Double {
                let frame = label.laidOutFrame
                var points: [(Double, Double)] = []
                for y in stride(from: 2.0, to: max(3.0, frame.height - 2), by: 2) {
                    for x in stride(from: 2.0, to: min(frame.width - 2, 80), by: 2) {
                        points.append((x, y))
                    }
                }
                let pixels = label.presentedPixels(at: points, in: window)
                guard pixels.count == points.count, pixels.count > 4 else { return 0 }
                var energy = 0.0
                for index in 1..<pixels.count {
                    let a = pixels[index - 1], b = pixels[index]
                    energy += abs(Double(Int(a & 0xff) - Int(b & 0xff)))
                    energy += abs(Double(Int((a >> 8) & 0xff) - Int((b >> 8) & 0xff)))
                    energy += abs(Double(Int((a >> 16) & 0xff) - Int((b >> 16) & 0xff)))
                }
                return energy / Double(pixels.count)
            }

            let survivor = try XCTUnwrap(host.views(WinUILabelView.self).first { $0.text == "Codex" })
            let idleEnergy = edgeEnergy(survivor)
            withAnimation(.snappy) {
                names.wrappedValue.removeLast()
            }
            var siblingBlur: [String] = []
            var energies: [Double] = []
            for frame in 0..<12 {
                host.step()
                host.frame()
                let labels = host.views(WinUILabelView.self)
                for label in labels where label.text != "d fd" && label.blur > 0.2 {
                    siblingBlur.append("\(label.text)@\(frame)=\(label.blur)")
                }
                if let current = labels.first(where: { $0.text == "Codex" }) {
                    energies.append(edgeEnergy(current))
                }
            }
            XCTAssertTrue(siblingBlur.isEmpty, "surviving settings rows must stay sharp: \(siblingBlur)")
            XCTAssertGreaterThan(idleEnergy, 1, "the idle Codex row must paint readable edges")
            XCTAssertTrue(energies.contains { $0 >= idleEnergy * 0.55 },
                          "surviving Codex row went soft during sibling deletion: idle \(idleEnergy) → \(energies)")
        }
    }

    func testDeletingANavigationSettingsRowKeepsSurvivingRowsSharpAndInPlace() throws {
        try onUIThread {
            let names = State(wrappedValue: ["Codex", "Codex 3", "Gemini", "TokenDance", "d fd"])
            let host = WinUIRenderer.running(room: LayoutSize(width: 520, height: 640)) {
                NavigationStack {
                    ScrollView {
                        LazyVStack {
                            Text("管理模型及账户")
                            VStack(spacing: 4) {
                                ForEach(names.wrappedValue, id: \.self) { name in
                                    NavigationLink {
                                        Text(name)
                                    } label: {
                                        Text(name)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .frame(height: 40)
                                    }
                                    .transition(.blur.combined(with: .scale(scale: 0.8, anchor: .top)).animation(.snappy.speed(2)))
                                }
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 16)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            Text("变更快照")
                        }
                        .padding(16)
                    }
                }
            }
            let window = try XCTUnwrap(host.window)
            let restore = try WinUITestHost.raiseForPresentedPixels(window)
            defer { restore() }
            for _ in 0..<10 { host.step(); host.frame() }
            let survivor = try XCTUnwrap(host.views(WinUILabelView.self).first { $0.text == "Codex" })
            let idleY = survivor.origin.y
            withAnimation(.snappy) { names.wrappedValue.removeLast() }
            var origins: [Double] = []
            var siblingBlur: [String] = []
            for _ in 0..<14 {
                host.step()
                host.frame()
                if let current = host.views(WinUILabelView.self).first(where: { $0.text == "Codex" }) {
                    origins.append(current.origin.y)
                }
                for label in host.views(WinUILabelView.self) where label.text != "d fd" && label.blur > 0.2 {
                    siblingBlur.append(label.text)
                }
            }
            XCTAssertTrue(siblingBlur.isEmpty, "surviving navigation rows must stay sharp: \(siblingBlur)")
            XCTAssertFalse(origins.isEmpty)
            XCTAssertTrue(origins.allSatisfy { abs($0 - idleY) <= 2 },
                          "surviving Codex row moved during last-row deletion: idle \(idleY) → \(origins)")
        }
    }
}
