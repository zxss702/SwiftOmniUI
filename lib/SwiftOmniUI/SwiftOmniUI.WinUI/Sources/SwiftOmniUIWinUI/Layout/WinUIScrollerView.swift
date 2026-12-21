//
//  WinUIScrollerView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/5.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

enum WinUIScrollViewport: Equatable {
    case ready(Rect)
    case notReady
    case failed
}

/// WinUI's `ScrollViewer`, which a ScrollView stands over its whole room around the document it moves.
/// Design: docs/design/platforms/winui/layout.md#scrolling
@MainActor
final class WinUIScrollerView: WinUIView {
    /// Says where the view stands after it changed, in DIPs.
    var onScrolled: ((Point) -> Void)?

    /// The actual offset reported by ViewChanged or an animation-start notice.
    var nextOffset: Point?

    /// The reported animation endpoint; it does not select the realized viewport.
    var finalOffset: Point?

    /// Says the user took hold of the scroller, or let go of it.
    var onHeld: ((Bool) -> Void)?

    /// A live gesture or throw. Scroll samples only record the offset; the
    /// display frame realizes the window once.
    private(set) var holding = false

    /// Besides `onScrolled`, what each move of the view also tells - a lazy
    /// run whose window it is. Weakly held: a dead ear hears nothing and is
    /// dropped.
    var ears: [WinUIScrollEar] = []
    private var controllerJump: (target: Point, correlation: Int32)?
    private var controllerJumpQueued = false

    /// Controller requests can arrive several times before the presenter moves.
    /// Prepare only the last destination after the native input callback returns.
    /// The native correlation rejects work cancelled or replaced by a program move.
    func prepareControllerJump(to target: Point, correlation: Int32) {
        (placingLayout as? WinUIScrollView)?.cancelReaderDestination()
        controllerJump = (target, correlation)
        guard !controllerJumpQueued else { return }
        controllerJumpQueued = true
        WinUIDoorbell.afterPass { [weak self] in
            guard let self else { return }
            self.controllerJumpQueued = false
            let jump = self.controllerJump
            self.controllerJump = nil
            let pending = swiftomniui_winui_scroller_pending_jump_id(self.handle)
            guard !self.isDetached, let jump,
                  pending == jump.correlation || pending == -1 else { return }
            self.ears.removeAll { $0.owner == nil }
            for ear in self.ears { (ear.controllerAnnounce ?? ear.announce)?(jump.target) }
        }
    }

    init() {
        super.init(allocation: { swiftomniui_winui_hosted_viewport_make($0) }) {
            number in swiftomniui_winui_scroller_make(number)
        }
    }

    /// The document it moves, the ways it scrolls, and its bars.
    func set(
        content: WinUIView, orientation: Axis, verticalBar: ScrollIndicatorVisibility,
        horizontalBar: ScrollIndicatorVisibility
    ) {
        let way: Int32 = switch orientation {
        case .horizontal: 1
        case .both: 2
        case .neither: 3
        default: 0
        }
        swiftomniui_winui_scroller_set(handle, content.presentationHandle, way, Self.bar(verticalBar), Self.bar(horizontalBar))
    }

    /// Whether each axis moves at all: WinUI's own `ScrollMode` - 0 off, 1 on, 2 where the content fills the view.
    func setModes(vertical: Int32, horizontal: Int32, inputDisabled: Bool) {
        swiftomniui_winui_scroller_modes(handle, vertical, horizontal, inputDisabled)
    }

    func setSnapStride(_ stride: Point) {
        swiftomniui_winui_scroller_snap_stride(handle, stride.x, stride.y)
    }

    private static func bar(_ visibility: ScrollIndicatorVisibility) -> Int32 {
        switch visibility {
        case .visible: 1
        case .hidden: 2
        default: 0
        }
    }

    /// The room the bars floating over the scroller keep from its indicators, in DIPs: each indicator's track
    /// starts past a bar's extent on its own edge, the document's room untouched.
    func insetScrollbars(_ insets: EdgeInsets) {
        swiftomniui_winui_scroller_insets(handle, insets.top, insets.right, insets.bottom, insets.left)
    }

    /// Moves the view to `target` at once; the scroller says where it stands once it has moved.
    /// Each ear hears the landing first, so a lazy run can realize its window
    /// before the compositor shows the new offset.
    func move(to target: Point) {
        WinUILayoutEngine.shared.invalidateWindowOrigins()
        for ear in ears { ear.announce?(target) }
        swiftomniui_winui_scroller_move(handle, target.x, target.y, false)
    }

    /// Where the view stands, and the farthest it reaches, in DIPs.
    var standing: (offset: Point, reach: Point) {
        var values = [0.0, 0.0, 0.0, 0.0]
        swiftomniui_winui_scroller_offset(handle, &values)
        return (Point(x: values[0], y: values[1]), Point(x: values[2], y: values[3]))
    }

    /// A missing native viewport is pending work, never a zero or previous frame.
    /// The relay resumes the scroll ears after a native layout makes it ready.
    func viewport(of descendant: WinUIView) -> WinUIScrollViewport {
        var values = [Double](repeating: .nan, count: 6)
        switch swiftomniui_winui_scroller_viewport(handle, descendant.handle, &values) {
        case SwiftOmniUIViewportReady:
            return .ready(Rect(values[0], values[1], values[2], values[3]))
        case SwiftOmniUIViewportNotReady:
            return .notReady
        default:
            return .failed
        }
    }

    /// The presenter inside measures and arranges again too: it picks the anchor it holds the view by before the
    /// document moves.
    override func invalidateNativeMeasure() {
        super.invalidateNativeMeasure()
        swiftomniui_winui_scroller_invalidate_presenter(handle)
    }

    override func held(_ holding: Bool) {
        self.holding = holding
        onHeld?(holding)
    }

    override func detach() {
        super.detach()
        onScrolled = nil
        onHeld = nil
        ears = []
        controllerJump = nil
    }
}

/// One that hears a scroller's moves - a lazy run listening for its window.
@MainActor
final class WinUIScrollEar {
    /// Whose ear it is; nil once that view has left.
    weak var owner: AnyObject?

    /// What the move says.
    let moved: () -> Void

    /// A display-frame observation, separate from native layout/scroll notices.
    var frame: (() -> Void)?

    /// What a program's move to a target says before the scroller moves: the landing to prepare for.
    var announce: ((Point) -> Void)?

    /// What the scroller's own bar says as its thumb or track moves the view: a
    /// continuous user scroll, not a program jump, so the view keeps its anchor.
    var controllerAnnounce: ((Point) -> Void)?

    init(owner: AnyObject, moved: @escaping () -> Void) {
        self.owner = owner
        self.moved = moved
    }
}
