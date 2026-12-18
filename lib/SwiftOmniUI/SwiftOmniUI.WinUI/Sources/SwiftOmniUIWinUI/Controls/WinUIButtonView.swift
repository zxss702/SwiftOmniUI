//
//  WinUIButtonView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A WinUI `Button`: its caption, its look, whether it takes a press, and the click it raises.
@MainActor
final class WinUIButtonView: WinUIView {
    override var isPlatformViewOverlay: Bool { true }
    override var takesDirection: Bool { true }

    private var hasViewLabel = false
    private var loadedSubscribed = false
    private var attachmentMeasurePending = false
    private var hasCustomLook = false
    private var appliedStyle: ButtonStyleKind = .automatic
    private var appliedCornerRadius: Double = -1
    private var appliedOn: Bool? = nil
    private var appliedShortcut: KeyboardShortcut? = nil
    private static var loadedButtons: [WinUIButtonView] = []
    private static var loadedButtonsPending = false
    private var caption = ""
    private var picture: ImageSource?
    private var pictureSize: (Double?, Double?) = (nil, nil)
    private var picturePosition: IconPosition = .leading
    private var pictureSpacing: Double = 8
    private var pictureAspect: ContentMode = .fit
    private weak var labelRoot: WinUIView?
    private var destinationWidth: Double?
    override var controlStateOpacity: Double { hasViewLabel && !enabled ? 0.5 : 1 }

    var remainingLabelWidthChange: Double? {
        guard let destinationWidth else { return nil }
        let minimum = desiredSize.width
        return max(destinationWidth, minimum) - max(placedFrame.width, minimum)
    }

    /// A custom SwiftUI label owns its intrinsic size. The native image panel
    /// intentionally reports no desired size because Swift places it itself,
    /// so asking WinUI's Button to measure that panel would make an image-only
    /// label collapse to zero. Measure the label through SOUI's layout model
    /// whenever this button owns the label directly.
    override func measure(width: Double?, height: Double?) -> LayoutSize {
        guard hasViewLabel, let labelRoot else {
            return super.measure(width: width, height: height)
        }
        let native = super.measure(width: width, height: height)
        let label: LayoutSize
        if let layout = labelRoot as? WinUILayoutView {
            let proposal = ProposedViewSize(width: width, height: height)
            label = height == nil
                ? layout.naturalSize(width: width)
                : layout.naturalSize(proposal: proposal)
        } else {
            label = labelRoot.measure(width: width, height: height)
        }
        return LayoutSize(width: max(native.width, label.width), height: max(native.height, label.height))
    }

    override func travels(to destination: Rect?) {
        destinationWidth = destination?.width
    }

    override func firstTextBaseline(in size: LayoutSize) -> Double? {
        guard hasViewLabel, let labelRoot else { return nil }
        if let layout = labelRoot as? WinUILayoutView {
            let content = layout.naturalSize(proposal: ProposedViewSize(width: size.width, height: size.height))
            let inner = LayoutSize(width: min(size.width, content.width), height: min(size.height, content.height))
            guard let baseline = layout.firstTextBaseline(in: inner) else { return nil }
            return max(0, (size.height - inner.height) / 2) + baseline
        }
        return labelRoot.firstTextBaseline(in: size)
    }

    /// An arbitrary label may paint its own foreground/background. Native
    /// ForegroundDisabled alone cannot affect those explicitly drawn colors.
    func setFace(_ face: WinUIView?) {
        guard face != nil || hasViewLabel else { return }
        if labelRoot !== face {
            if labelRoot?.nativeContentOwner === self { labelRoot?.nativeContentOwner = nil }
            labelRoot = face
            face?.nativeContentOwner = self
            invalidateMeasure()
        }
        hasViewLabel = face != nil
        if let face {
            ensureLoadedSubscribed()
            swiftomniui_winui_button_set_face(handle, face.presentationHandle)
        } else if picture != nil && !isToolbarControl {
            showPicture()
        } else {
            swiftomniui_winui_set_caption(handle, caption)
        }
        setOpacity(opacity)
    }

    private func ensureLoadedSubscribed() {
        guard !isToolbarControl, !loadedSubscribed else { return }
        loadedSubscribed = true
        swiftomniui_winui_button_on_loaded(handle, number) { number in
            MainActor.assumeIsolated {
                guard let button = WinUIView.find(number) as? WinUIButtonView,
                      !button.attachmentMeasurePending else { return }
                button.attachmentMeasurePending = true
                WinUIButtonView.loadedButtons.append(button)
                guard !WinUIButtonView.loadedButtonsPending else { return }
                WinUIButtonView.loadedButtonsPending = true
                WinUIDoorbell.afterPass {
                    let buttons = WinUIButtonView.loadedButtons
                    WinUIButtonView.loadedButtons = []
                    WinUIButtonView.loadedButtonsPending = false
                    var changed: [WinUIView] = []
                    for button in buttons {
                        button.attachmentMeasurePending = false
                        guard !button.isDetached, button.isAttached else { continue }
                        // The platform template can add size on Loaded even after
                        // the button was already parented in the visual tree.
                        if button.refreshMeasurementsAfterAttachment(includingAttached: true) {
                            changed.append(button)
                        }
                    }
                    if !changed.isEmpty {
                        WinUILayoutView.commitAttachedTextMeasurements(changed)
                    }
                }
            }
        }
    }

    /// What the button does when the user clicks it, holds it down and lets it go.
    var onClicked: (() -> Void)?
    var onPressed: (() -> Void)?
    var onReleased: (() -> Void)?

    /// What a staying-pressed button reports when a press flips it - `isOn`
    /// worn on the element at all makes it one.
    var onToggled: ((Bool) -> Void)?

    /// The platform's button, or - `toolbar` - the bar's own, whose icon slot and label WinUI draws.
    init(toolbar: Bool = false) {
        super.init { number in toolbar ? swiftomniui_winui_toolbar_button_make(number) : swiftomniui_winui_button_make(number) }
        isToolbarControl = toolbar
        if !toolbar { ensureLoadedSubscribed() }
    }

    /// The caption.
    func setText(_ text: String) {
        caption = text
        guard !hasViewLabel else { return }
        if picture != nil && !isToolbarControl { showPicture() }
        else { swiftomniui_winui_set_caption(handle, text) }
    }

    /// AppBar keeps its native icon slot. Only a standard caption uses the ordinary ToggleButton's picture face;
    /// an independently authored SwiftUI label continues to own Content.
    func setIcon(_ picture: ImageSource?, width: Double?, height: Double?,
                 position: IconPosition, spacing: Double?, aspect: ContentMode) {
        if isToolbarControl {
            let files = picture.map(\.file).flatMap { $0.isEmpty ? nil : PictureArithmetic.files(for: $0) } ?? []
            swiftomniui_winui_toolbar_button_set_icon(
                handle, picture?.symbol ?? "", files.map { $0 + "\n" }.joined(), width ?? -1, height ?? -1)
            return
        }
        let hadPicture = self.picture != nil
        self.picture = picture
        pictureSize = (width, height)
        picturePosition = position
        pictureSpacing = max(0, spacing ?? 8)
        pictureAspect = aspect
        if !hasViewLabel && (hadPicture || picture != nil) { showPicture() }
    }

    private func showPicture() {
        let files = picture.map(\.file).flatMap { $0.isEmpty ? nil : PictureArithmetic.files(for: $0) } ?? []
        swiftomniui_winui_button_set_picture(
            handle, caption, picture?.symbol ?? "", files.map { $0 + "\n" }.joined(),
            pictureSize.0 ?? -1, pictureSize.1 ?? -1, picturePosition.rawValue, pictureSpacing, pictureAspect.rawValue)
        invalidateMeasure()
    }

    /// The caption the button shows now, read back from WinUI.
    var text: String {
        WinUIView.words(of: handle)
    }

    /// What fills and outlines the button; nil for the platform's own.
    func setLook(background: HostValue?, stroke: HostValue?, strokeWidth: Double?) {
        if isToolbarControl { return }
        if background == nil && stroke == nil && !hasCustomLook { return }
        hasCustomLook = background != nil || stroke != nil
        let (fill, outline) = (WinUIBrush(background), WinUIBrush(stroke))
        let width = BoxArithmetic.outlineWidth(stroke: stroke, width: strokeWidth)
        paint("look", followsSize: fill.followsSize || outline.followsSize) { [weak self, handle] size in
            // The bar's button keeps WinUI's own look.
            if self?.isToolbarControl == true { return }
            fill.withRelayBrush(over: size) { fill in
                outline.withRelayBrush(over: size) { outline in
                    swiftomniui_winui_button_set_look(
                        handle, fill, outline, width, PressedFill.underPointer, PressedFill.pressed)
                }
            }
        }
    }

    func setCornerRadius(shape: HostValue?, style: ButtonStyleKind?) {
        guard !isToolbarControl else { return }
        let radius: Double = switch shape.map(BoxArithmetic.outline) {
        case .roundedRectangle(let radius)?: radius
        case .unevenRoundedRectangle(let cornerRadius)?: BoxArithmetic.clockwise(cornerRadius).max() ?? 0
        case .ellipse?, .capsule?, .circle?: .greatestFiniteMagnitude
        case .rectangle?: 0
        // WinUI's rounded presenter clips the whole label, including
        // backgrounds travelling between plain buttons via matched geometry.
        case nil: style == .plain ? 0 : -1
        }
        guard radius != appliedCornerRadius else { return }
        appliedCornerRadius = radius
        swiftomniui_winui_button_set_corner_radius(handle, radius)
    }

    /// The logical style, mapped to the theme style WinUI names for it.
    func setStyle(_ style: ButtonStyleKind?) {
        if isToolbarControl { return }
        let resolved = style ?? .automatic
        guard resolved != appliedStyle else { return }
        appliedStyle = resolved
        swiftomniui_winui_button_set_style(handle, resolved.rawValue)
    }

    /// The keyboard shortcut, as the `VirtualKey` and `VirtualKeyModifiers`
    /// numbers used by native window key routing.
    func setShortcut(_ shortcut: KeyboardShortcut?) {
        guard shortcut != appliedShortcut else { return }
        appliedShortcut = shortcut
        let (key, modifiers) = shortcut.map(WinUIKeyboardShortcut.numbers) ?? (0, 0)
        swiftomniui_winui_button_set_shortcut(handle, number, key, modifiers)
    }

    /// The staying-pressed look, or none: `nil` makes the button momentary
    /// again; worn at all the press keeps, and the user's flips come back
    /// through `onToggled`.
    func setOn(_ on: Bool?) {
        guard on != appliedOn else { return }
        appliedOn = on
        swiftomniui_winui_button_set_on(handle, on != nil ? 1 : 0, (on ?? false) ? 1 : 0)
    }

    override func toggled(_ on: Bool) {
        onToggled?(on)
    }

    override func clicked() {
        onClicked?()
    }

    override func held(_ holding: Bool) {
        (holding ? onPressed : onReleased)?()
    }

    /// Only a caption-only button is recycled: one wearing an authored label
    /// owns a child view through `nativeContentOwner`, and detaching it would
    /// strand that view. A plain button's whole face is re-applied on reuse.
    override var canRecycle: Bool {
        super.canRecycle && !hasViewLabel
    }

    override func prepareForRecycle() {
        onClicked = nil
        onPressed = nil
        onReleased = nil
        onToggled = nil
        caption = ""
        picture = nil
        pictureSize = (nil, nil)
        picturePosition = .leading
        pictureSpacing = 8
        pictureAspect = .fit
        destinationWidth = nil
        attachmentMeasurePending = false
        setShortcut(nil)
        setOn(nil)
        super.prepareForRecycle()
    }

    override func detach() {
        if labelRoot?.nativeContentOwner === self { labelRoot?.nativeContentOwner = nil }
        labelRoot = nil
        setShortcut(nil)
        super.detach()
        onClicked = nil
        onPressed = nil
        onReleased = nil
        onToggled = nil
    }
}
