// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// The native toolbar owns this surface; the authored view remains owned by
/// its mounted element and keeps its logical placing layout.
@MainActor
final class WinUISafeAreaBarHost: WinUILayoutView {
    let bar: WinUIView
    private var contribution: [Double] = []
    private var measurePending = false
    private var released = false
    private struct Ancestor {
        weak var view: WinUIView?
    }
    private var drawingAncestors: [Ancestor] = []
    var onSourcePlaced: (() -> Void)?
    var spacing: Double {
        max(0, bar.sourceElement?.parent?.number(.spacing) ?? 0)
    }

    init(bar: WinUIView) {
        self.bar = bar
        super.init()
        allowsNativeSafeBars = true
        bar.nativeSafeBarOwner = self
        var ancestor = bar.sourceElement?.parent
        while let element = ancestor {
            if let view = element.winUI.view {
                view.followPromotedBar(bar)
                drawingAncestors.append(Ancestor(view: view))
            }
            ancestor = element.parent
        }
        bar.placingLayout?.holdChildren()
        updateBackground()
    }

    func updateBackground() {
        // One window surface clips Acrylic to enabled chrome/bar regions.
        // A second brush here would blur/tint the shared surface again.
        swiftomniui_winui_safe_area_host_set_background(handle, bar.sourceElement?.safeBarBackgroundHidden != true)
        setChildren([bar])
    }

    /// Logical contribution changes are committed outside native layout.
    func sourcePlaced(_ frame: Rect) {
        onSourcePlaced?()
        let metric = [frame.height, spacing]
        let widthMatches = allocatedBounds.width > 0 && abs(allocatedBounds.width - frame.width) <= 0.5
        guard metric != contribution || !widthMatches else { return }
        contribution = metric
        guard !measurePending else { return }
        measurePending = true
        WinUIDoorbell.afterInitialLayout { [weak self] in
            guard let self else { return }
            self.measurePending = false
            guard !self.released else { return }
            self.direction = self.bar.sourceElement?.layoutDirection ?? .leftToRight
            self.invalidateMeasurements()
        }
    }

    override func contentSize(width: Double?) -> LayoutSize {
        let item = WinUILayoutItem(view: bar, values: bar.sourceElement?.winUI.resolvedLayoutValues ?? LayoutValues())
        let size = SingleChildArithmetic.size(of: item, padding: EdgeInsets(0), width: width)
        return LayoutSize(width: size.width, height: size.height + spacing)
    }

    override var hasNativeProposals: Bool { true }

    override func nativeProposals(width: Double?, size: LayoutSize) -> [NativeProposal] {
        let item = WinUILayoutItem(view: bar, values: bar.sourceElement?.winUI.resolvedLayoutValues ?? LayoutValues())
        let bounds = Rect(0, 0, width ?? size.width, max(0, size.height - spacing))
        return [NativeProposal(view: bar, place: SingleChildArithmetic.place(
            of: item, in: bounds, padding: EdgeInsets(0), direction: direction))]
    }

    override func arrange(in bounds: Rect) {
        bar.updateSafeBarDrawing()
        for proposal in preparedLayoutPlan(in: bounds) { proposal.view?.layout(proposal.place) }
    }

    /// Detach from the native toolbar before returning ownership to the
    /// logical panel. Never insert one control into two native parents.
    func releaseBar() {
        guard !released else { return }
        released = true
        for ancestor in drawingAncestors { ancestor.view?.unfollowPromotedBar(bar) }
        drawingAncestors.removeAll()
        onSourcePlaced = nil
        setChildren([])
        bar.nativeSafeBarOwner = nil
        bar.clearSafeBarDrawing()
        bar.placingLayout?.holdChildren()
    }
}
