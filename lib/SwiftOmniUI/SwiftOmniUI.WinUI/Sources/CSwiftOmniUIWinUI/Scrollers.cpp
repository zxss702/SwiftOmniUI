// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// Self-owned DirectComposition ScrollPanel:
// - Independent compositor-thread 120Hz+ scrolling via InteractionTracker + VisualInteractionSource
// - Native Precision Touchpad 1:1 tracking, Windows wheel physics & inertia, edge rubber-band bounce
// - Periodic LTR/RTL inertia snap points via InteractionTrackerInertiaRestingValue
// - Pixel-perfect Win11 Fluent scrollbars (2 DIP collapsed / 12 DIP expanded capsule track + 6 DIP
//   centered thumb + 12x12 DIP Fluent triangle arrows, zero-jump two-state geometry, ExpressionAnimation)
// - Pure algebraic viewport calculation immune to compositor Translation desync (zero white screens)

#include "DirectScroll.h"
#include "AcrylicScene.h"
#include "PathGeometry.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <functional>
#include <memory>
#include <unordered_map>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Composition.h>
#include <winrt/Microsoft.UI.Composition.Interactions.h>
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.Numerics.h>
#include <winrt/Windows.System.h>

using namespace swiftomniui;
namespace composition = winrt::Microsoft::UI::Composition;
namespace interactions = winrt::Microsoft::UI::Composition::Interactions;
namespace hosting = winrt::Microsoft::UI::Xaml::Hosting;
namespace media = winrt::Microsoft::UI::Xaml::Media;
namespace input = winrt::Microsoft::UI::Xaml::Input;
namespace uiinput = winrt::Microsoft::UI::Input;

namespace {

struct DirectScrollPanel;

std::unordered_map<void *, DirectScrollPanel *> &liveDirectScrollers() {
    static std::unordered_map<void *, DirectScrollPanel *> map;
    return map;
}

std::unordered_map<void *, winrt::weak_ref<xaml::FrameworkElement>> &registeredScrollAnchors() {
    static std::unordered_map<void *, winrt::weak_ref<xaml::FrameworkElement>> map;
    return map;
}

bool isDescendantOf(xaml::DependencyObject element, xaml::DependencyObject const &ancestor) {
    for (; element; element = media::VisualTreeHelper::GetParent(element)) {
        if (element == ancestor) return true;
    }
    return false;
}

double systemWheelScrollLines() {
    UINT lines = 3;
    if (SystemParametersInfoW(SPI_GETWHEELSCROLLLINES, 0, &lines, 0)) {
        if (lines == WHEEL_PAGESCROLL) return -1.0;
        if (lines > 0 && lines <= 100) return static_cast<double>(lines);
    }
    return 3.0;
}

// Crisp 6x4 DIP Win11 Fluent solid triangle centered inside a 12x12 DIP arrow button.
composition::CompositionGeometricClip makeArrowTriangleClip(
    composition::Compositor const &compositor, int dir // 0=up, 1=down, 2=left, 3=right
) {
    std::vector<double> cmds;
    switch (dir) {
    case 0: // Up
        cmds = {0, 6.0, 4.0, 1, 9.0, 8.0, 1, 3.0, 8.0, 4};
        break;
    case 1: // Down
        cmds = {0, 3.0, 4.0, 1, 9.0, 4.0, 1, 6.0, 8.0, 4};
        break;
    case 2: // Left
        cmds = {0, 4.0, 6.0, 1, 8.0, 3.0, 1, 8.0, 9.0, 4};
        break;
    default: // Right
        cmds = {0, 8.0, 6.0, 1, 4.0, 3.0, 1, 4.0, 9.0, 4};
        break;
    }
    auto geom = pathGeometry(cmds.data(), static_cast<int32_t>(cmds.size()), false);
    auto path = compositionPath(geom.as<ID2D1Geometry>(), false);
    return compositor.CreateGeometricClip(compositor.CreatePathGeometry(path));
}

struct ScrollbarVisualHost : controls::PanelT<ScrollbarVisualHost> {
    winrt::Windows::Foundation::Size MeasureOverride(winrt::Windows::Foundation::Size) {
        return {0.0f, 0.0f};
    }
    winrt::Windows::Foundation::Size ArrangeOverride(winrt::Windows::Foundation::Size final) {
        return final;
    }
};

struct DirectScrollTrackerOwner
    : winrt::implements<DirectScrollTrackerOwner, interactions::IInteractionTrackerOwner> {
    DirectScrollPanel *owner = nullptr;

    explicit DirectScrollTrackerOwner(DirectScrollPanel *owner) : owner(owner) {}

    void CustomAnimationStateEntered(
        interactions::InteractionTracker const &,
        interactions::InteractionTrackerCustomAnimationStateEnteredArgs const &
    );
    void IdleStateEntered(
        interactions::InteractionTracker const &,
        interactions::InteractionTrackerIdleStateEnteredArgs const &
    );
    void InertiaStateEntered(
        interactions::InteractionTracker const &,
        interactions::InteractionTrackerInertiaStateEnteredArgs const &args
    );
    void InteractingStateEntered(
        interactions::InteractionTracker const &,
        interactions::InteractionTrackerInteractingStateEnteredArgs const &
    );
    void RequestIgnored(
        interactions::InteractionTracker const &,
        interactions::InteractionTrackerRequestIgnoredArgs const &args
    );
    void ValuesChanged(
        interactions::InteractionTracker const &,
        interactions::InteractionTrackerValuesChangedArgs const &args
    );
};

struct DirectScrollPanel : controls::PanelT<DirectScrollPanel> {
    int64_t view;
    void *registeredKey = nullptr;

    // Logical scroll state
    int32_t orientation = 0; // 0=vertical, 1=horizontal, 2=both, 3=neither
    int32_t verticalBar = 0; // 0=auto, 1=visible, 2=hidden
    int32_t horizontalBar = 0;
    int32_t verticalMode = 1; // 0=disabled, 1=enabled(always bounce), 2=basedOnSize
    int32_t horizontalMode = 0;
    bool inputDisabled = false;

    double viewportW = 0.0;
    double viewportH = 0.0;
    double extentW = 0.0;
    double extentH = 0.0;
    double scrollX = 0.0;
    double scrollY = 0.0;
    std::array<double, 2> snapStride{0.0, 0.0};
    xaml::Thickness insets{};

    // Wheel accumulation & rubber-band bounce state
    bool wheelAnimating = false;
    bool programmaticAnimating = false;
    double wheelTargetX = 0.0;
    double wheelTargetY = 0.0;
    // Active animation / inertia landing endpoint reported to Swift's WinUIScrollerView.finalOffset
    bool hasFlight = false;
    double flightX = 0.0;
    double flightY = 0.0;
    std::chrono::steady_clock::time_point lastWheelTime{};
    winrt::Microsoft::UI::Dispatching::DispatcherQueueTimer bounceTimer{nullptr};

    // InteractionTracker state
    bool trackerInteracting = false;
    bool trackerInInertia = false;
    bool trackerInCustomAnim = false;
    bool reportedHeld = false;

    double lastMaxScrollX = -1.0;
    double lastMaxScrollY = -1.0;
    double lastMinTrackerX = 1e9;
    double lastMinTrackerY = 1e9;
    double lastMaxTrackerX = -1e9;
    double lastMaxTrackerY = -1e9;
    // The tracker owns input. Reflow shifts the document origin, never the tracker position.
    // Logical position = tracker.Position + anchorOffset, including while idle.
    double anchorOffsetX = 0.0;
    double anchorOffsetY = 0.0;
    // Cached VisualInteractionSource mode state to avoid redundant DWM commits on every ArrangeOverride.
    bool interactionModesInitialized = false;
    bool cachedAllowV = false;
    bool cachedAllowH = false;
    bool cachedHasScrollV = false;
    bool cachedHasScrollH = false;
    int32_t cachedVerticalMode = -1;
    int32_t cachedHorizontalMode = -1;
    std::array<double, 2> lastConfiguredSnap{0.0, 0.0};
    double lastSnapMaxX = -1.0;
    double lastSnapMaxY = -1.0;

    // Jump correlation for controller / programmatic jumps
    int32_t nextCorrelation = 1;
    int32_t pendingJump = -1;
    int32_t latestPositionRequest = 0;
    double pendingX = 0.0;
    double pendingY = 0.0;
    // Anchor displacement reported directly by lazy rows during content Arrange
    double pendingAnchorShiftX = 0.0;
    double pendingAnchorShiftY = 0.0;
    double anchorOverflowX = 0.0;
    double anchorOverflowY = 0.0;

    // Content & DirectComposition objects
    xaml::UIElement content{nullptr};
    controls::Panel barHost{nullptr};
    composition::Compositor compositor{nullptr};
    composition::CompositionPropertySet exprSource{nullptr};
    composition::CompositionPropertySet anchorProps{nullptr};
    interactions::InteractionTracker tracker{nullptr};
    interactions::VisualInteractionSource interactionSource{nullptr};
    winrt::com_ptr<DirectScrollTrackerOwner> trackerOwner;
    bool contentTranslationBound = false;

    // Win11 Fluent Scrollbar visuals
    composition::ContainerVisual barRoot{nullptr};
    composition::SpriteVisual vTrack{nullptr};
    composition::ShapeVisual vThumb{nullptr};
    composition::CompositionSpriteShape vThumbShape{nullptr};
    composition::SpriteVisual vDecArrow{nullptr};
    composition::SpriteVisual vIncArrow{nullptr};
    composition::SpriteVisual hTrack{nullptr};
    composition::ShapeVisual hThumb{nullptr};
    composition::CompositionSpriteShape hThumbShape{nullptr};
    composition::SpriteVisual hDecArrow{nullptr};
    composition::SpriteVisual hIncArrow{nullptr};

    composition::CompositionColorBrush vTrackBrush{nullptr};
    composition::CompositionColorBrush hTrackBrush{nullptr};
    composition::CompositionColorBrush vThumbBrush{nullptr};
    composition::CompositionColorBrush hThumbBrush{nullptr};
    composition::CompositionColorBrush vDecArrowBrush{nullptr};
    composition::CompositionColorBrush vIncArrowBrush{nullptr};
    composition::CompositionColorBrush hDecArrowBrush{nullptr};
    composition::CompositionColorBrush hIncArrowBrush{nullptr};

    composition::CompositionRoundedRectangleGeometry vTrackGeom{nullptr};
    composition::CompositionRoundedRectangleGeometry hTrackGeom{nullptr};

    // Scrollbar thumb ExpressionAnimations bound to tracker.Position + live PropertySets
    // (mutating a PropertySet scalar forces immediate DirectComposition re-evaluation even while idle)
    composition::ExpressionAnimation vThumbOffsetExpr{nullptr};
    composition::ExpressionAnimation hThumbOffsetExpr{nullptr};
    composition::CompositionPropertySet vBarProps{nullptr};
    composition::CompositionPropertySet hBarProps{nullptr};

    enum class BarHit : int32_t {
        None = 0,
        VThumb, VTrack, VDecArrow, VIncArrow,
        HThumb, HTrack, HDecArrow, HIncArrow
    };

    BarHit hoveredPart = BarHit::None;
    BarHit pressedPart = BarHit::None;
    bool barsHoveringV = false;
    bool barsHoveringH = false;
    bool barsVisible = false;
    bool vBarShown = false;
    bool hBarShown = false;
    float lastVTrackW = -1.0f, lastVTrackH = -1.0f;
    float lastHTrackW = -1.0f, lastHTrackH = -1.0f;
    float lastVExprStart = -1e9f, lastVExprTravel = -1e9f, lastVExprMax = -1e9f;
    float lastHExprStart = -1e9f, lastHExprTravel = -1e9f, lastHExprMax = -1e9f;

    winrt::Microsoft::UI::Dispatching::DispatcherQueueTimer hideTimer{nullptr};
    winrt::Microsoft::UI::Dispatching::DispatcherQueueTimer arrowRepeatTimer{nullptr};
    int32_t repeatingArrowDir = 0; // 1=VDec, 2=VInc, 3=HDec, 4=HInc

    // Scrollbar thumb drag state
    bool draggingV = false;
    bool draggingH = false;
    uint32_t dragPointerId = 0;
    double dragStartPointer = 0.0;
    double dragStartOffset = 0.0;

    // Layout watch & observer hooks
    int64_t layoutWatchView = 0;
    void (*layoutWatchCallback)(int64_t) = nullptr;
    double lastWatchedViewportW = -1.0;
    double lastWatchedViewportH = -1.0;
    double lastWatchedExtentW = -1.0;
    double lastWatchedExtentH = -1.0;
    bool hasWatchedOnce = false;

    std::vector<std::function<void()>> changeObservers;
    std::vector<winrt::weak_ref<xaml::FrameworkElement>> pendingViewports;
    bool hasArrangedOnce = false;

    explicit DirectScrollPanel(int64_t view) : view(view) {
        UseLayoutRounding(false);
        Background(media::SolidColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0}));

        barHost = winrt::make<ScrollbarVisualHost>().as<controls::Panel>();
        barHost.Tag(winrt::box_value(L"directScrollbarHost"));
        barHost.IsHitTestVisible(false);
        barHost.UseLayoutRounding(false);
        controls::Canvas::SetZIndex(barHost, 100);
        Children().Append(barHost);

        Loaded(guarded("loading direct scroll panel", [this](auto const &, auto const &) {
            ensureComposition();
            attachMaskInput();
            bindContentVisual();
            syncTrackerBounds();
            updateScrollbars();
            IInspectable projected = *this;
            auto selfEl = projected.as<xaml::FrameworkElement>();
            registerAcrylicScroller(selfEl);
            updateAcrylicScroller(selfEl, insets);
            flushPendingViewports();
            notifyObservers(false);
        }));
        Unloaded(guarded("detaching masked scroll input", [this](auto const &, auto const &) {
            // XAML can deliver an old Unloaded after reparenting and Loaded.
            // Only the final detach owns the current input source.
            if (!maskInput || IsLoaded()) return;
            if (auto parent = maskInput.Parent()) parent.Children().Remove(maskInput);
            maskInput = nullptr;
            IInspectable projected = *this;
            connectInput(hosting::ElementCompositionPreview::GetElementVisual(projected.as<xaml::UIElement>()));
        }));
        ActualThemeChanged(guarded("theming direct scrollbars", [this](auto const &, auto const &) {
            updateScrollbarColors();
        }));
        PointerWheelChanged(guarded("scrolling with wheel", [this](auto const &, input::PointerRoutedEventArgs const &args) {
            handleWheel(args);
        }));
        PointerPressed(guarded("pressing direct scroll panel", [this](auto const &, input::PointerRoutedEventArgs const &args) {
            handlePointerPressed(args);
        }));
        PointerMoved(guarded("moving pointer in direct scroll panel", [this](auto const &, input::PointerRoutedEventArgs const &args) {
            handlePointerMoved(args);
        }));
        PointerReleased(guarded("releasing pointer in direct scroll panel", [this](auto const &, input::PointerRoutedEventArgs const &args) {
            handlePointerReleased(args);
        }));
        PointerCanceled(guarded("canceling pointer in direct scroll panel", [this](auto const &, input::PointerRoutedEventArgs const &args) {
            handlePointerReleased(args);
        }));
        PointerCaptureLost(guarded("losing scrollbar capture", [this](auto const &, input::PointerRoutedEventArgs const &) {
            endDragAndArrowRepeat();
        }));
        PointerExited(guarded("exiting scroll viewport", [this](auto const &, input::PointerRoutedEventArgs const &) {
            if (!draggingV && !draggingH && (barsHoveringV || barsHoveringH || hoveredPart != BarHit::None)) {
                barsHoveringV = false;
                barsHoveringH = false;
                hoveredPart = BarHit::None;
                updateScrollbars();
                scheduleBarAutoHide();
            }
        }));
    }

    ~DirectScrollPanel() {
        if (trackerOwner) trackerOwner->owner = nullptr;
        if (hideTimer) hideTimer.Stop();
        if (bounceTimer) bounceTimer.Stop();
        if (arrowRepeatTimer) arrowRepeatTimer.Stop();
        if (registeredKey) {
            liveDirectScrollers().erase(registeredKey);
            registeredKey = nullptr;
        }
    }

    double scrollableW() const { return std::max(0.0, extentW - viewportW); }
    double scrollableH() const { return std::max(0.0, extentH - viewportH); }

    // The compositor translates content from tracker.Position. ValuesChanged
    // copies that position into scrollX/scrollY on the UI thread, which can
    // trail the visual by one or more frames while lazy rows are being built.
    // Viewport and offset reads during a live gesture must use the displayed
    // tracker position so realization aims at what is actually on screen.
    bool trackerDrivingDisplay() const {
        return tracker && (reportedHeld || trackerInteracting || trackerInInertia
            || trackerInCustomAnim || wheelAnimating || programmaticAnimating);
    }

    void displayedScroll(double &x, double &y) const {
        x = scrollX;
        y = scrollY;
        if (!trackerDrivingDisplay()) return;
        try {
            auto pos = tracker.Position();
            if (std::isfinite(pos.x) && std::isfinite(pos.y)) {
                x = std::clamp(static_cast<double>(pos.x) + anchorOffsetX, 0.0, scrollableW());
                y = std::clamp(static_cast<double>(pos.y) + anchorOffsetY, 0.0, scrollableH());
            }
        } catch (...) {
        }
    }

    bool canScrollVertical() const {
        if (inputDisabled || orientation == 1 || orientation == 3 || verticalMode == 0) return false;
        if (verticalMode == 2) return scrollableH() > 0.5;
        return true;
    }

    bool canScrollHorizontal() const {
        if (inputDisabled || orientation == 0 || orientation == 3 || horizontalMode == 0) return false;
        if (horizontalMode == 2) return scrollableW() > 0.5;
        return true;
    }

    bool canBounceVertical() const {
        if (inputDisabled || orientation == 1 || orientation == 3 || verticalMode == 0) return false;
        return verticalMode == 1 || (verticalMode == 2 && scrollableH() > 0.5);
    }

    bool canBounceHorizontal() const {
        if (inputDisabled || orientation == 0 || orientation == 3 || horizontalMode == 0) return false;
        return horizontalMode == 1 || (horizontalMode == 2 && scrollableW() > 0.5);
    }

    void attachImplicitBarAnimations(composition::Visual const &v, int ms, composition::CompositionSpriteShape const &shape = nullptr) {
        if (!compositor || !v || !swiftomniui_winui_animations_enabled()) return;
        auto ease = compositor.CreateCubicBezierEasingFunction({0.1f, 0.9f}, {0.2f, 1.0f});
        auto opacityAnim = compositor.CreateScalarKeyFrameAnimation();
        opacityAnim.Target(L"Opacity");
        opacityAnim.Duration(std::chrono::milliseconds(ms));
        opacityAnim.InsertExpressionKeyFrame(1.0f, L"this.FinalValue", ease);
        auto col = compositor.CreateImplicitAnimationCollection();
        col.Insert(L"Opacity", opacityAnim);
        v.ImplicitAnimations(col);
        if (shape) {
            auto inset = compositor.CreateVector2KeyFrameAnimation();
            inset.Target(L"Offset");
            inset.Duration(std::chrono::milliseconds(ms));
            inset.InsertExpressionKeyFrame(1.0f, L"this.FinalValue", ease);
            auto animations = compositor.CreateImplicitAnimationCollection();
            animations.Insert(L"Offset", inset);
            shape.ImplicitAnimations(animations);
        }
    }

    composition::SpriteVisual maskInput{nullptr};

    void connectInput(composition::Visual const &visual) {
        if (interactionSource) tracker.InteractionSources().Remove(interactionSource);
        interactionSource = interactions::VisualInteractionSource::Create(visual);
        interactionSource.ManipulationRedirectionMode(
            interactions::VisualInteractionSourceRedirectionMode::CapableTouchpadAndPointerWheel);
        interactionSource.ScaleSourceMode(interactions::InteractionSourceMode::Disabled);
        interactionSource.ScaleChainingMode(interactions::InteractionChainingMode::Auto);
        interactionSource.IsPositionXRailsEnabled(true);
        interactionSource.IsPositionYRailsEnabled(true);
        tracker.InteractionSources().Add(interactionSource);
        interactionModesInitialized = false;
        syncInteractionModes();
    }

    // The alpha mask displays a surface sampled from an opacity-zero branch.
    // Mount the same tracker's interaction source on the visible side instead.
    // Keep the rectangle local to this viewport, even when the mask is wider.
    void attachMaskInput() {
        if (maskInput) return;
        IInspectable projected = *this;
        auto self = projected.as<xaml::FrameworkElement>();
        for (auto node = media::VisualTreeHelper::GetParent(self); node; node = media::VisualTreeHelper::GetParent(node)) {
            if (isDirectScrollPanel(node)) return;
            auto panel = node.try_as<controls::Panel>();
            if (!panel || winrt::unbox_value_or<winrt::hstring>(panel.Tag(), L"") != L"maskSource") continue;
            auto owner = media::VisualTreeHelper::GetParent(panel).try_as<xaml::UIElement>();
            if (!owner || !panel.IsHitTestVisible()) return;
            auto layer = hosting::ElementCompositionPreview::GetElementChildVisual(owner).try_as<composition::ContainerVisual>();
            if (!layer) return;
            maskInput = compositor.CreateSpriteVisual();
            maskInput.Brush(compositor.CreateColorBrush({0, 0, 0, 0}));
            layer.Children().InsertAtTop(maskInput);
            updateMaskInput();
            connectInput(maskInput);
            return;
        }
    }

    void updateMaskInput() {
        if (!maskInput) return;
        IInspectable projected = *this;
        float x = 0, y = 0;
        for (auto node = projected.as<xaml::DependencyObject>(); node; node = media::VisualTreeHelper::GetParent(node)) {
            auto element = node.try_as<xaml::FrameworkElement>();
            if (!element) continue;
            if (winrt::unbox_value_or<winrt::hstring>(element.Tag(), L"") == L"maskSource") break;
            auto slot = controls::Primitives::LayoutInformation::GetLayoutSlot(element);
            x += slot.X;
            y += slot.Y;
        }
        maskInput.Offset({x, y, 0});
        maskInput.Size({float(viewportW), float(viewportH)});
        maskInput.IsHitTestVisible(IsHitTestVisible() && !inputDisabled);
    }

    void ensureComposition() {
        if (compositor) return;
        IInspectable projected = *this;
        auto self = projected.as<xaml::UIElement>();
        auto selfVisual = hosting::ElementCompositionPreview::GetElementVisual(self);
        compositor = selfVisual.Compositor();

        if (!tracker) {
            trackerOwner = winrt::make_self<DirectScrollTrackerOwner>(this);
            tracker = interactions::InteractionTracker::CreateWithOwner(compositor, *trackerOwner);
            tracker.MinPosition({0.0f, 0.0f, 0.0f});
            tracker.MaxPosition({static_cast<float>(scrollableW()), static_cast<float>(scrollableH()), 0.0f});
            tracker.MinScale(1.0f);
            tracker.MaxScale(1.0f);

            connectInput(selfVisual);
            syncSnapModifiers();
        }

        if (!anchorProps) {
            anchorProps = compositor.CreatePropertySet();
            anchorProps.InsertVector3(L"Offset", {
                static_cast<float>(anchorOffsetX), static_cast<float>(anchorOffsetY), 0.0f});
        }

        if (!exprSource) {
            exprSource = compositor.CreatePropertySet();
            exprSource.InsertVector3(L"Position", {static_cast<float>(scrollX), static_cast<float>(scrollY), 0.0f});
            exprSource.InsertVector3(L"MinPosition", {0.0f, 0.0f, 0.0f});
            exprSource.InsertVector3(L"MaxPosition", {static_cast<float>(scrollableW()), static_cast<float>(scrollableH()), 0.0f});
            if (tracker) {
                auto posExpr = compositor.CreateExpressionAnimation(L"tracker.Position + anchor.Offset");
                posExpr.SetReferenceParameter(L"tracker", tracker);
                posExpr.SetReferenceParameter(L"anchor", anchorProps);
                exprSource.StartAnimation(L"Position", posExpr);
            }
        }

        if (!barRoot && barHost) {
            barRoot = compositor.CreateContainerVisual();
            barRoot.IsHitTestVisible(false);
            hosting::ElementCompositionPreview::SetElementChildVisual(barHost, barRoot);

            auto makeSprite = [&](composition::CompositionColorBrush &brushOut) {
                auto s = compositor.CreateSpriteVisual();
                brushOut = compositor.CreateColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0});
                s.Brush(brushOut);
                s.IsHitTestVisible(false);
                s.Opacity(0.0f);
                s.IsVisible(false);
                attachImplicitBarAnimations(s, 167);
                barRoot.Children().InsertAtTop(s);
                return s;
            };

            auto makeThumb = [&](composition::CompositionColorBrush &brushOut, composition::CompositionSpriteShape &shape) {
                auto thumb = compositor.CreateShapeVisual();
                auto geom = compositor.CreateRoundedRectangleGeometry();
                shape = compositor.CreateSpriteShape(geom);
                brushOut = compositor.CreateColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0});
                shape.FillBrush(brushOut);
                thumb.Shapes().Append(shape);

                // Animate only the inner edge. Draw the caps at their final on-screen aspect ratio.
                auto size = compositor.CreateExpressionAnimation(L"thumb.Size - inset.Offset");
                size.SetReferenceParameter(L"thumb", thumb);
                size.SetReferenceParameter(L"inset", shape);
                geom.StartAnimation(L"Size", size);
                auto radius = compositor.CreateExpressionAnimation(L"Vector2(0.5f, 0.5f) * Min(rect.Size.X, rect.Size.Y)");
                radius.SetReferenceParameter(L"rect", geom);
                geom.StartAnimation(L"CornerRadius", radius);

                thumb.IsHitTestVisible(false);
                thumb.Opacity(0.0f);
                thumb.IsVisible(false);
                attachImplicitBarAnimations(thumb, 167, shape);
                barRoot.Children().InsertAtTop(thumb);
                return thumb;
            };

            vTrack = makeSprite(vTrackBrush);
            vDecArrow = makeSprite(vDecArrowBrush);
            vIncArrow = makeSprite(vIncArrowBrush);
            vThumb = makeThumb(vThumbBrush, vThumbShape);

            hTrack = makeSprite(hTrackBrush);
            hDecArrow = makeSprite(hDecArrowBrush);
            hIncArrow = makeSprite(hIncArrowBrush);
            hThumb = makeThumb(hThumbBrush, hThumbShape);

            vTrackGeom = compositor.CreateRoundedRectangleGeometry();
            vTrack.Clip(compositor.CreateGeometricClip(vTrackGeom));
            hTrackGeom = compositor.CreateRoundedRectangleGeometry();
            hTrack.Clip(compositor.CreateGeometricClip(hTrackGeom));

            vDecArrow.Size({12.0f, 12.0f});
            vIncArrow.Size({12.0f, 12.0f});
            hDecArrow.Size({12.0f, 12.0f});
            hIncArrow.Size({12.0f, 12.0f});
            vDecArrow.Clip(makeArrowTriangleClip(compositor, 0));
            vIncArrow.Clip(makeArrowTriangleClip(compositor, 1));
            hDecArrow.Clip(makeArrowTriangleClip(compositor, 2));
            hIncArrow.Clip(makeArrowTriangleClip(compositor, 3));

            updateScrollbarColors();
        }
    }

    void bindContentVisual() {
        if (!content || !compositor || !tracker || !anchorProps) return;
        if (contentTranslationBound) return;
        auto expr = compositor.CreateExpressionAnimation(
            L"Vector3(-(tracker.Position.X + anchor.Offset.X), -(tracker.Position.Y + anchor.Offset.Y), 0)");
        expr.Target(L"Translation");
        expr.SetReferenceParameter(L"tracker", tracker);
        expr.SetReferenceParameter(L"anchor", anchorProps);
        content.StartAnimation(expr);
        contentTranslationBound = true;
    }

    void syncAnchorProps() {
        if (anchorProps) {
            anchorProps.InsertVector3(L"Offset", {
                static_cast<float>(anchorOffsetX),
                static_cast<float>(anchorOffsetY),
                0.0f});
        }
    }

    void syncInteractionModes() {
        if (!interactionSource) return;
        bool allowV = canScrollVertical();
        bool allowH = canScrollHorizontal();
        bool hasScrollV = scrollableH() > 0.5;
        bool hasScrollH = scrollableW() > 0.5;

        if (interactionModesInitialized
            && allowV == cachedAllowV && allowH == cachedAllowH
            && hasScrollV == cachedHasScrollV && hasScrollH == cachedHasScrollH
            && verticalMode == cachedVerticalMode && horizontalMode == cachedHorizontalMode) {
            return;
        }
        interactionModesInitialized = true;
        cachedAllowV = allowV;
        cachedAllowH = allowH;
        cachedHasScrollV = hasScrollV;
        cachedHasScrollH = hasScrollH;
        cachedVerticalMode = verticalMode;
        cachedHorizontalMode = horizontalMode;

        interactionSource.PositionYSourceMode(
            allowV ? interactions::InteractionSourceMode::EnabledWithInertia
                   : interactions::InteractionSourceMode::Disabled);
        interactionSource.PositionXSourceMode(
            allowH ? interactions::InteractionSourceMode::EnabledWithInertia
                   : interactions::InteractionSourceMode::Disabled);

        // Chaining mode matches SwiftUI scrollBounceBehavior:
        // mode 1 = always bounce (Never chain), mode 2 = basedOnSize (Auto if scrollable, Always if fits).
        if (!allowV) {
            interactionSource.PositionYChainingMode(interactions::InteractionChainingMode::Always);
        } else if (verticalMode == 1) {
            interactionSource.PositionYChainingMode(interactions::InteractionChainingMode::Never);
        } else {
            interactionSource.PositionYChainingMode(
                hasScrollV ? interactions::InteractionChainingMode::Auto
                           : interactions::InteractionChainingMode::Always);
        }

        if (!allowH) {
            interactionSource.PositionXChainingMode(interactions::InteractionChainingMode::Always);
        } else if (horizontalMode == 1) {
            interactionSource.PositionXChainingMode(interactions::InteractionChainingMode::Never);
        } else {
            interactionSource.PositionXChainingMode(
                hasScrollH ? interactions::InteractionChainingMode::Auto
                           : interactions::InteractionChainingMode::Always);
        }

        auto wheelCfg = interactionSource.PointerWheelConfig();
        // Redirect vertical wheel to DWM InteractionTracker when vertical scrolling is active.
        // For horizontal-only scrollers, disable Y redirection so vertical wheel falls through to
        // handleWheel() where it maps seamlessly to horizontal scrolling.
        wheelCfg.PositionYSourceMode(
            (allowV && (hasScrollV || verticalMode == 1))
                ? interactions::InteractionSourceRedirectionMode::Enabled
                : interactions::InteractionSourceRedirectionMode::Disabled);
        wheelCfg.PositionXSourceMode(
            (allowH && (hasScrollH || horizontalMode == 1))
                ? interactions::InteractionSourceRedirectionMode::Enabled
                : interactions::InteractionSourceRedirectionMode::Disabled);
    }

    void syncSnapModifiers() {
        if (!tracker || !compositor) return;
        double maxX = scrollableW();
        double maxY = scrollableH();
        if (std::abs(snapStride[0] - lastConfiguredSnap[0]) < 1e-4
            && std::abs(snapStride[1] - lastConfiguredSnap[1]) < 1e-4
            && std::abs(maxX - lastSnapMaxX) < 0.5
            && std::abs(maxY - lastSnapMaxY) < 0.5) {
            return;
        }
        lastConfiguredSnap = snapStride;
        lastSnapMaxX = maxX;
        lastSnapMaxY = maxY;

        auto configureAxis = [&](double stride, double maxPos, bool horizontal) {
            std::vector<interactions::InteractionTrackerInertiaModifier> mods;
            if (stride != 0.0 && std::isfinite(stride) && maxPos > 0.5) {
                auto mod = interactions::InteractionTrackerInertiaRestingValue::Create(compositor);
                mod.Condition(compositor.CreateExpressionAnimation(L"true"));
                // Snap in document coordinates. Tracker limits move with the document origin.
                std::wstring axis = horizontal ? L".X" : L".Y";
                auto natural = L"this.Target.NaturalRestingPosition" + axis;
                auto minimum = L"this.Target.MinPosition" + axis;
                auto maximum = L"this.Target.MaxPosition" + axis;
                auto snapped = stride > 0.0
                    ? minimum + L" + Round((" + natural + L" - " + minimum + L") / stride) * stride"
                    : maximum + L" - Round((" + maximum + L" - " + natural + L") / stride) * stride";
                auto rest = compositor.CreateExpressionAnimation(
                    L"Clamp(" + snapped + L", " + minimum + L", " + maximum + L")");
                rest.SetScalarParameter(L"stride", static_cast<float>(std::abs(stride)));
                mod.RestingValue(rest);
                mods.push_back(mod);
            }
            if (horizontal) tracker.ConfigurePositionXInertiaModifiers(mods);
            else tracker.ConfigurePositionYInertiaModifiers(mods);
        };

        configureAxis(snapStride[0], maxX, true);
        configureAxis(snapStride[1], maxY, false);
    }

    void syncTrackerBounds() {
        double maxX = scrollableW();
        double maxY = scrollableH();
        if (tracker) {
            double minTX = -anchorOffsetX;
            double minTY = -anchorOffsetY;
            double maxTX = maxX - anchorOffsetX;
            double maxTY = maxY - anchorOffsetY;
            if (std::abs(minTX - lastMinTrackerX) > 0.05 || std::abs(minTY - lastMinTrackerY) > 0.05
                || std::abs(maxTX - lastMaxTrackerX) > 0.05 || std::abs(maxTY - lastMaxTrackerY) > 0.05) {
                lastMinTrackerX = minTX;
                lastMinTrackerY = minTY;
                lastMaxTrackerX = maxTX;
                lastMaxTrackerY = maxTY;
                tracker.MinPosition({static_cast<float>(minTX), static_cast<float>(minTY), 0.0f});
                tracker.MaxPosition({static_cast<float>(maxTX), static_cast<float>(maxTY), 0.0f});
            }
            if (std::abs(maxX - lastMaxScrollX) > 0.05 || std::abs(maxY - lastMaxScrollY) > 0.05) {
                lastMaxScrollX = maxX;
                lastMaxScrollY = maxY;
                if (exprSource) {
                    exprSource.InsertVector3(L"MaxPosition", {static_cast<float>(maxX), static_cast<float>(maxY), 0.0f});
                }
            }
            syncInteractionModes();
            syncSnapModifiers();
        }
    }

    // MARK: - InteractionTracker Owner Callbacks

    void onTrackerValuesChanged(float px, float py) {
        double nextX = (std::isfinite(px) ? static_cast<double>(px) : 0.0) + anchorOffsetX;
        double nextY = (std::isfinite(py) ? static_cast<double>(py) : 0.0) + anchorOffsetY;
        double clampedX = std::clamp(nextX, 0.0, scrollableW());
        double clampedY = std::clamp(nextY, 0.0, scrollableH());
        bool changed = std::abs(clampedX - scrollX) > 1e-4 || std::abs(clampedY - scrollY) > 1e-4;
        const double previousY = scrollY;
        scrollX = clampedX;
        scrollY = clampedY;
        if (changed) {
            showBarsTemporarily();
            const double range = scrollableH();
            notifyObservers(acrylicScrollEdges(previousY, range) != acrylicScrollEdges(scrollY, range));
            double fx = hasFlight ? std::clamp(flightX, 0.0, scrollableW()) : scrollX;
            double fy = hasFlight ? std::clamp(flightY, 0.0, scrollableH()) : scrollY;
            callbacks.scrolling(view, scrollX, scrollY, fx, fy);
        }
    }

    void onTrackerInteractingEntered() {
        wheelAnimating = false;
        programmaticAnimating = false;
        hasFlight = false;
        if (bounceTimer) bounceTimer.Stop();
        trackerInteracting = true;
        if (!reportedHeld) {
            reportedHeld = true;
            callbacks.held(view, true);
        }
        showBarsTemporarily();
    }

    void onTrackerInertiaEntered(winrt::Windows::Foundation::Numerics::float3 resting) {
        trackerInInertia = true;
        if (!reportedHeld) {
            reportedHeld = true;
            callbacks.held(view, true);
        }
        double rx = std::clamp(static_cast<double>(resting.x) + anchorOffsetX, 0.0, scrollableW());
        double ry = std::clamp(static_cast<double>(resting.y) + anchorOffsetY, 0.0, scrollableH());
        hasFlight = true;
        flightX = rx;
        flightY = ry;
        callbacks.scrolling(view, scrollX, scrollY, rx, ry);
        showBarsTemporarily();
    }

    void onTrackerCustomAnimationEntered() {
        trackerInCustomAnim = true;
        if (!reportedHeld) {
            reportedHeld = true;
            callbacks.held(view, true);
        }
        showBarsTemporarily();
    }

    void onTrackerIdleEntered() {
        bool wasActive = trackerInteracting || trackerInInertia || trackerInCustomAnim || reportedHeld;
        trackerInteracting = false;
        trackerInInertia = false;
        trackerInCustomAnim = false;
        wheelAnimating = false;
        programmaticAnimating = false;
        hasFlight = false;
        if (reportedHeld) {
            reportedHeld = false;
            callbacks.held(view, false);
        }
        if (wasActive) {
            callbacks.scrolled(view, scrollX, scrollY);
        }
        scheduleBarAutoHide();
        if (wasActive && layoutWatchCallback) {
            layoutWatchCallback(layoutWatchView);
        }
    }

    // MARK: - Win11 Fluent Scrollbars

    void updateScrollbarColors() {
        if (!vThumbBrush) return;
        bool dark = ActualTheme() == xaml::ElementTheme::Dark;

        auto trackColor = dark
            ? winrt::Windows::UI::Color{0xCC, 0x2C, 0x2C, 0x2C}
            : winrt::Windows::UI::Color{0xE6, 0xF9, 0xF9, 0xF9};
        vTrackBrush.Color(trackColor);
        hTrackBrush.Color(trackColor);

        auto thumbColorFor = [&](bool pressed, bool hovered, bool expanded) -> winrt::Windows::UI::Color {
            if (dark) {
                if (pressed) return {0xCC, 0xFF, 0xFF, 0xFF};
                if (hovered) return {0xB3, 0xFF, 0xFF, 0xFF};
                return {static_cast<uint8_t>(expanded ? 0x8B : 0x7A), 0xFF, 0xFF, 0xFF};
            } else {
                if (pressed) return {0xB3, 0x00, 0x00, 0x00};
                if (hovered) return {0x9B, 0x00, 0x00, 0x00};
                return {static_cast<uint8_t>(expanded ? 0x72 : 0x68), 0x00, 0x00, 0x00};
            }
        };

        auto arrowColorFor = [&](BarHit part) -> winrt::Windows::UI::Color {
            bool pressed = (pressedPart == part);
            bool hovered = (hoveredPart == part);
            if (dark) {
                if (pressed) return {0xCC, 0xFF, 0xFF, 0xFF};
                if (hovered) return {0xB8, 0xFF, 0xFF, 0xFF};
                return {0x8B, 0xFF, 0xFF, 0xFF};
            } else {
                if (pressed) return {0xA6, 0x00, 0x00, 0x00};
                if (hovered) return {0x99, 0x00, 0x00, 0x00};
                return {0x72, 0x00, 0x00, 0x00};
            }
        };

        vThumbBrush.Color(thumbColorFor(draggingV, hoveredPart == BarHit::VThumb, barsHoveringV));
        hThumbBrush.Color(thumbColorFor(draggingH, hoveredPart == BarHit::HThumb, barsHoveringH));
        vDecArrowBrush.Color(arrowColorFor(BarHit::VDecArrow));
        vIncArrowBrush.Color(arrowColorFor(BarHit::VIncArrow));
        hDecArrowBrush.Color(arrowColorFor(BarHit::HDecArrow));
        hIncArrowBrush.Color(arrowColorFor(BarHit::HIncArrow));
    }

    struct BarMetrics {
        bool shown = false;
        bool expanded = false;
        bool showArrows = false;
        float trackX = 0, trackY = 0, trackW = 0, trackH = 0;
        float travelStart = 0, travelLen = 0;
        float thumbX = 0, thumbY = 0, thumbW = 0, thumbH = 0;
        float decX = 0, decY = 0, incX = 0, incY = 0;
    };

    bool hasVerticalBarPotentially() const {
        return verticalBar != 2 && orientation != 1 && orientation != 3 && scrollableH() > 0.5 && viewportH > 16.0;
    }

    bool hasHorizontalBarPotentially() const {
        return horizontalBar != 2 && orientation != 0 && orientation != 3 && scrollableW() > 0.5 && viewportW > 16.0;
    }

    BarMetrics computeVerticalBar() const {
        BarMetrics m{};
        double sw = scrollableH();
        if (!hasVerticalBarPotentially()) return m;
        bool expanded = barsHoveringV || draggingV
            || pressedPart == BarHit::VDecArrow || pressedPart == BarHit::VIncArrow;
        if (verticalBar == 0 && !barsVisible && !expanded) return m;

        float top = static_cast<float>(std::max(0.0, insets.Top));
        float bottom = static_cast<float>(std::max(0.0, insets.Bottom));
        if (hasHorizontalBarPotentially()) bottom += 12.0f;
        float trackH = std::max(0.0f, static_cast<float>(viewportH) - top - bottom);
        if (trackH < 20.0f) return m;

        // Identical travel range and center line in BOTH collapsed (2 DIP) and expanded (6 DIP)
        // states so expanding/collapsing produces ZERO horizontal or vertical jump.
        bool arrows = trackH >= 52.0f;
        float arrowPad = arrows ? 16.0f : 2.0f;
        float travelStart = top + arrowPad;
        float travelLen = std::max(12.0f, trackH - arrowPad * 2.0f);

        float ratio = static_cast<float>(std::clamp(viewportH / std::max(1.0, extentH), 0.05, 1.0));
        float thumbH = std::clamp(travelLen * ratio, 24.0f, travelLen);
        float progress = static_cast<float>(std::clamp(scrollY / std::max(1.0, sw), 0.0, 1.0));
        float thumbY = travelStart + (travelLen - thumbH) * progress;

        constexpr float trackW = 12.0f;
        float trackX = std::max(0.0f, static_cast<float>(viewportW) - trackW - 1.0f);
        // WinUI 3 Fluent 2 alignment: collapsed 2 DIP indicator aligns to the RIGHT edge
        // of the expanded 6 DIP thumb (trackX + 9.0f) and expands leftward on hover.
        float thumbRight = trackX + 9.0f;
        float thumbW = expanded ? 6.0f : 2.0f;
        float thumbX = thumbRight - thumbW;

        m.shown = true;
        m.expanded = expanded;
        m.showArrows = arrows;
        m.trackX = trackX;
        m.trackY = top;
        m.trackW = trackW;
        m.trackH = trackH;
        m.travelStart = travelStart;
        m.travelLen = travelLen;
        m.thumbX = thumbX;
        m.thumbY = thumbY;
        m.thumbW = thumbW;
        m.thumbH = thumbH;
        m.decX = trackX;
        m.decY = top + 2.0f;
        m.incX = trackX;
        m.incY = top + trackH - 14.0f;
        return m;
    }

    BarMetrics computeHorizontalBar() const {
        BarMetrics m{};
        double sw = scrollableW();
        if (!hasHorizontalBarPotentially()) return m;
        bool expanded = barsHoveringH || draggingH
            || pressedPart == BarHit::HDecArrow || pressedPart == BarHit::HIncArrow;
        if (horizontalBar == 0 && !barsVisible && !expanded) return m;

        float left = static_cast<float>(std::max(0.0, insets.Left));
        float right = static_cast<float>(std::max(0.0, insets.Right));
        if (hasVerticalBarPotentially()) right += 12.0f;
        float trackW = std::max(0.0f, static_cast<float>(viewportW) - left - right);
        if (trackW < 20.0f) return m;

        bool arrows = trackW >= 52.0f;
        float arrowPad = arrows ? 16.0f : 2.0f;
        float travelStart = left + arrowPad;
        float travelLen = std::max(12.0f, trackW - arrowPad * 2.0f);

        float ratio = static_cast<float>(std::clamp(viewportW / std::max(1.0, extentW), 0.05, 1.0));
        float thumbW = std::clamp(travelLen * ratio, 24.0f, travelLen);
        float progress = static_cast<float>(std::clamp(scrollX / std::max(1.0, sw), 0.0, 1.0));
        float thumbX = travelStart + (travelLen - thumbW) * progress;

        constexpr float trackH = 12.0f;
        float trackY = std::max(0.0f, static_cast<float>(viewportH) - trackH - 1.0f);
        // WinUI 3 Fluent 2 alignment: collapsed 2 DIP indicator aligns to the BOTTOM edge
        // of the expanded 6 DIP thumb (trackY + 9.0f) and expands upward on hover.
        float thumbBottom = trackY + 9.0f;
        float thumbH = expanded ? 6.0f : 2.0f;
        float thumbY = thumbBottom - thumbH;

        m.shown = true;
        m.expanded = expanded;
        m.showArrows = arrows;
        m.trackX = left;
        m.trackY = trackY;
        m.trackW = trackW;
        m.trackH = trackH;
        m.travelStart = travelStart;
        m.travelLen = travelLen;
        m.thumbX = thumbX;
        m.thumbY = thumbY;
        m.thumbW = thumbW;
        m.thumbH = thumbH;
        m.decX = left + 2.0f;
        m.decY = trackY;
        m.incX = left + trackW - 14.0f;
        m.incY = trackY;
        return m;
    }

    void updateRoundedClip(
        composition::CompositionRoundedRectangleGeometry const &geom,
        float &lastW, float &lastH, float w, float h
    ) {
        if (!geom) return;
        if (std::abs(lastW - w) < 0.05f && std::abs(lastH - h) < 0.05f) return;
        lastW = w;
        lastH = h;
        float radius = std::min(w, h) * 0.5f;
        geom.Size({w, h});
        geom.CornerRadius({radius, radius});
    }

    void updateScrollbars() {
        if (!barRoot || !vThumb) return;
        bool anyActive = (verticalBar == 1 || horizontalBar == 1)
            || barsVisible || barsHoveringV || barsHoveringH || draggingV || draggingH;
        if (!anyActive && !vBarShown && !hBarShown) return;

        updateScrollbarColors();

        // Vertical Scrollbar
        auto vm = computeVerticalBar();
        if (vm.shown) {
            vBarShown = true;
            vTrack.Offset({vm.trackX, vm.trackY, 0.0f});
            vTrack.Size({vm.trackW, vm.trackH});
            updateRoundedClip(vTrackGeom, lastVTrackW, lastVTrackH, vm.trackW, vm.trackH);
            vTrack.IsVisible(true);
            vTrack.Opacity(vm.expanded ? 1.0f : 0.0f);

            bool arrowsOn = vm.expanded && vm.showArrows;
            vDecArrow.Offset({vm.decX, vm.decY, 0.0f});
            vIncArrow.Offset({vm.incX, vm.incY, 0.0f});
            vDecArrow.IsVisible(vm.showArrows);
            vIncArrow.IsVisible(vm.showArrows);
            vDecArrow.Opacity(arrowsOn ? 1.0f : 0.0f);
            vIncArrow.Opacity(arrowsOn ? 1.0f : 0.0f);

            constexpr float fullThumbW = 6.0f;
            float expandedThumbX = vm.trackX + 3.0f;
            vThumb.Size({fullThumbW, vm.thumbH});
            vThumbShape.Offset({fullThumbW - vm.thumbW, 0.0f});
            vThumb.IsVisible(true);
            vThumb.Opacity(1.0f);

            float maxTravel = std::max(0.0f, vm.travelLen - vm.thumbH);
            float maxScrollY = static_cast<float>(std::max(1.0, scrollableH()));
            if (tracker && compositor) {
                if (!vBarProps) {
                    vBarProps = compositor.CreatePropertySet();
                    vBarProps.InsertScalar(L"thumbX", expandedThumbX);
                    vBarProps.InsertScalar(L"travelStart", vm.travelStart);
                    vBarProps.InsertScalar(L"maxTravel", maxTravel);
                    vBarProps.InsertScalar(L"maxScroll", maxScrollY);
                } else {
                    vBarProps.InsertScalar(L"thumbX", expandedThumbX);
                    if (std::abs(lastVExprStart - vm.travelStart) > 0.05f
                        || std::abs(lastVExprTravel - maxTravel) > 0.05f
                        || std::abs(lastVExprMax - maxScrollY) > 0.05f) {
                        vBarProps.InsertScalar(L"travelStart", vm.travelStart);
                        vBarProps.InsertScalar(L"maxTravel", maxTravel);
                        vBarProps.InsertScalar(L"maxScroll", maxScrollY);
                    }
                }
                lastVExprStart = vm.travelStart;
                lastVExprTravel = maxTravel;
                lastVExprMax = maxScrollY;
                if (!vThumbOffsetExpr) {
                    vThumbOffsetExpr = compositor.CreateExpressionAnimation(
                        L"Vector3(p.thumbX, p.travelStart + Clamp((tracker.Position.Y + anchor.Offset.Y) / p.maxScroll, 0.0f, 1.0f) * p.maxTravel, 0.0f)");
                    vThumbOffsetExpr.SetReferenceParameter(L"tracker", tracker);
                    vThumbOffsetExpr.SetReferenceParameter(L"anchor", anchorProps);
                    vThumbOffsetExpr.SetReferenceParameter(L"p", vBarProps);
                    vThumb.StartAnimation(L"Offset", vThumbOffsetExpr);
                }
            } else {
                vThumb.Offset({expandedThumbX, vm.thumbY, 0.0f});
            }
        } else if (vBarShown) {
            vBarShown = false;
            vTrack.Opacity(0.0f);
            vDecArrow.Opacity(0.0f);
            vIncArrow.Opacity(0.0f);
            vThumb.Opacity(0.0f);
        }

        // Horizontal Scrollbar
        auto hm = computeHorizontalBar();
        if (hm.shown) {
            hBarShown = true;
            hTrack.Offset({hm.trackX, hm.trackY, 0.0f});
            hTrack.Size({hm.trackW, hm.trackH});
            updateRoundedClip(hTrackGeom, lastHTrackW, lastHTrackH, hm.trackW, hm.trackH);
            hTrack.IsVisible(true);
            hTrack.Opacity(hm.expanded ? 1.0f : 0.0f);

            bool arrowsOn = hm.expanded && hm.showArrows;
            hDecArrow.Offset({hm.decX, hm.decY, 0.0f});
            hIncArrow.Offset({hm.incX, hm.incY, 0.0f});
            hDecArrow.IsVisible(hm.showArrows);
            hIncArrow.IsVisible(hm.showArrows);
            hDecArrow.Opacity(arrowsOn ? 1.0f : 0.0f);
            hIncArrow.Opacity(arrowsOn ? 1.0f : 0.0f);

            constexpr float fullThumbH = 6.0f;
            float expandedThumbY = hm.trackY + 3.0f;
            hThumb.Size({hm.thumbW, fullThumbH});
            hThumbShape.Offset({0.0f, fullThumbH - hm.thumbH});
            hThumb.IsVisible(true);
            hThumb.Opacity(1.0f);

            float maxTravel = std::max(0.0f, hm.travelLen - hm.thumbW);
            float maxScrollX = static_cast<float>(std::max(1.0, scrollableW()));
            if (tracker && compositor) {
                if (!hBarProps) {
                    hBarProps = compositor.CreatePropertySet();
                    hBarProps.InsertScalar(L"thumbY", expandedThumbY);
                    hBarProps.InsertScalar(L"travelStart", hm.travelStart);
                    hBarProps.InsertScalar(L"maxTravel", maxTravel);
                    hBarProps.InsertScalar(L"maxScroll", maxScrollX);
                } else {
                    hBarProps.InsertScalar(L"thumbY", expandedThumbY);
                    if (std::abs(lastHExprStart - hm.travelStart) > 0.05f
                        || std::abs(lastHExprTravel - maxTravel) > 0.05f
                        || std::abs(lastHExprMax - maxScrollX) > 0.05f) {
                        hBarProps.InsertScalar(L"travelStart", hm.travelStart);
                        hBarProps.InsertScalar(L"maxTravel", maxTravel);
                        hBarProps.InsertScalar(L"maxScroll", maxScrollX);
                    }
                }
                lastHExprStart = hm.travelStart;
                lastHExprTravel = maxTravel;
                lastHExprMax = maxScrollX;
                if (!hThumbOffsetExpr) {
                    hThumbOffsetExpr = compositor.CreateExpressionAnimation(
                        L"Vector3(p.travelStart + Clamp((tracker.Position.X + anchor.Offset.X) / p.maxScroll, 0.0f, 1.0f) * p.maxTravel, p.thumbY, 0.0f)");
                    hThumbOffsetExpr.SetReferenceParameter(L"tracker", tracker);
                    hThumbOffsetExpr.SetReferenceParameter(L"anchor", anchorProps);
                    hThumbOffsetExpr.SetReferenceParameter(L"p", hBarProps);
                    hThumb.StartAnimation(L"Offset", hThumbOffsetExpr);
                }
            } else {
                hThumb.Offset({hm.thumbX, expandedThumbY, 0.0f});
            }
        } else if (hBarShown) {
            hBarShown = false;
            hTrack.Opacity(0.0f);
            hDecArrow.Opacity(0.0f);
            hIncArrow.Opacity(0.0f);
            hThumb.Opacity(0.0f);
        }
    }

    void showBarsTemporarily() {
        if (!barsVisible) {
            barsVisible = true;
            updateScrollbars();
        }
        scheduleBarAutoHide();
    }

    void scheduleBarAutoHide() {
        // Idle starts the countdown once for the entire gesture, including inertia.
        if (reportedHeld) return;
        if (verticalBar == 1 || horizontalBar == 1 || draggingV || draggingH || trackerInteracting) return;
        auto dq = DispatcherQueue();
        if (!dq) return;
        if (!hideTimer) {
            hideTimer = dq.CreateTimer();
            hideTimer.Interval(std::chrono::milliseconds(1100));
            hideTimer.IsRepeating(false);
            auto weak = get_weak();
            hideTimer.Tick([weak](auto const &, auto const &) {
                if (auto self = weak.get()) {
                    if (!self->barsHoveringV && !self->barsHoveringH
                        && !self->draggingV && !self->draggingH && !self->reportedHeld) {
                        self->barsVisible = false;
                        self->updateScrollbars();
                    }
                }
            });
        }
        hideTimer.Stop();
        hideTimer.Start();
    }

    void notifyObservers(bool checkChrome = true) {
        if (checkChrome) {
            IInspectable projected = *this;
            updateAcrylicScroller(projected.as<xaml::FrameworkElement>());
        }
        for (auto &fn : changeObservers) {
            if (fn) fn();
        }
    }

    double snapValue(double v, double stride, double maxV) const {
        if (stride == 0.0 || !std::isfinite(stride)) return std::clamp(v, 0.0, maxV);
        if (stride < 0.0) {
            double step = -stride;
            return std::clamp(maxV - std::round((maxV - v) / step) * step, 0.0, maxV);
        }
        return std::clamp(std::round(v / stride) * stride, 0.0, maxV);
    }

    void setOffsetInternal(double nextX, double nextY, bool notifySwift, bool showBars) {
        double clampedX = std::clamp(std::isfinite(nextX) ? nextX : 0.0, 0.0, scrollableW());
        double clampedY = std::clamp(std::isfinite(nextY) ? nextY : 0.0, 0.0, scrollableH());
        bool changed = std::abs(clampedX - scrollX) > 1e-4 || std::abs(clampedY - scrollY) > 1e-4;
        scrollX = clampedX;
        scrollY = clampedY;
        wheelTargetX = clampedX;
        wheelTargetY = clampedY;
        wheelAnimating = false;
        programmaticAnimating = false;
        hasFlight = false;
        trackerInCustomAnim = false;
        if (bounceTimer) bounceTimer.Stop();
        if (reportedHeld && !trackerInteracting && !trackerInInertia) {
            reportedHeld = false;
            callbacks.held(view, false);
            if (!showBars || !changed) scheduleBarAutoHide();
        }

        if (tracker) {
            syncTrackerBounds();
            latestPositionRequest = tracker.TryUpdatePosition(
                {static_cast<float>(scrollX - anchorOffsetX), static_cast<float>(scrollY - anchorOffsetY), 0.0f},
                interactions::InteractionTrackerClampingOption::Auto);
        } else if (content) {
            hosting::ElementCompositionPreview::SetIsTranslationEnabled(content, true);
            content.Translation({static_cast<float>(-scrollX), static_cast<float>(-scrollY), 0.0f});
        }
        if (exprSource && !tracker) {
            exprSource.InsertVector3(L"Position", {static_cast<float>(scrollX), static_cast<float>(scrollY), 0.0f});
        }

        if (showBars && changed) showBarsTemporarily();
        else updateScrollbars();

        if (changed) {
            notifyObservers();
            if (notifySwift) {
                callbacks.scrolled(view, scrollX, scrollY);
            }
        }
    }

    void scheduleSpringBounceBack(double clampedX, double clampedY) {
        auto dq = DispatcherQueue();
        if (!dq || !tracker || !compositor) return;
        if (!bounceTimer) {
            bounceTimer = dq.CreateTimer();
            bounceTimer.Interval(std::chrono::milliseconds(110));
            bounceTimer.IsRepeating(false);
        }
        bounceTimer.Stop();
        auto weak = get_weak();
        bounceTimer.Tick([weak, clampedX, clampedY](auto const &, auto const &) {
            auto self = weak.get();
            if (!self || !self->tracker || !self->compositor) return;
            auto spring = self->compositor.CreateSpringVector3Animation();
            spring.FinalValue(winrt::Windows::Foundation::Numerics::float3{
                static_cast<float>(clampedX - self->anchorOffsetX),
                static_cast<float>(clampedY - self->anchorOffsetY), 0.0f});
            spring.DampingRatio(0.82f);
            spring.Period(std::chrono::milliseconds(55));
            self->latestPositionRequest = self->tracker.TryUpdatePositionWithAnimation(spring);
        });
        bounceTimer.Start();
    }

    void animateTo(double targetX, double targetY, bool allowOverpanBounce = false) {
        double maxX = scrollableW();
        double maxY = scrollableH();
        double clampedX = snapValue(targetX, snapStride[0], maxX);
        double clampedY = snapValue(targetY, snapStride[1], maxY);

        // Optional rubber-band overpan when mouse wheel hits an edge with bounce enabled.
        double destX = clampedX;
        double destY = clampedY;
        bool bounced = false;
        if (allowOverpanBounce && swiftomniui_winui_animations_enabled()) {
            auto rubberBand = [](double overshoot) -> double {
                double mag = std::abs(overshoot);
                double damped = std::min(48.0, mag / (1.0 + mag / 96.0));
                return overshoot < 0.0 ? -damped : damped;
            };
            if (canBounceHorizontal() && (targetX < -0.5 || targetX > maxX + 0.5)) {
                double over = targetX < 0.0 ? targetX : (targetX - maxX);
                destX = clampedX + rubberBand(over);
                bounced = true;
            }
            if (canBounceVertical() && (targetY < -0.5 || targetY > maxY + 0.5)) {
                double over = targetY < 0.0 ? targetY : (targetY - maxY);
                destY = clampedY + rubberBand(over);
                bounced = true;
            }
        }

        wheelTargetX = clampedX;
        wheelTargetY = clampedY;

        if (!swiftomniui_winui_animations_enabled() || !tracker || !compositor
            || (!bounced && std::abs(destX - scrollX) < 0.5 && std::abs(destY - scrollY) < 0.5)) {
            setOffsetInternal(clampedX, clampedY, true, true);
            return;
        }

        wheelAnimating = allowOverpanBounce;
        programmaticAnimating = !allowOverpanBounce;
        hasFlight = true;
        flightX = clampedX;
        flightY = clampedY;
        trackerInCustomAnim = true;
        if (!reportedHeld) {
            reportedHeld = true;
            callbacks.held(view, true);
        }
        callbacks.scrolling(view, scrollX, scrollY, clampedX, clampedY);
        auto anim = compositor.CreateVector3KeyFrameAnimation();
        double dist = std::hypot(destX - scrollX, destY - scrollY);
        bool longJump = !allowOverpanBounce && !bounced && dist > 600.0;
        int64_t durationMs = bounced
            ? 110
            : (longJump
                ? std::clamp<int64_t>(static_cast<int64_t>(240.0 + dist * 0.45), 240, 2500)
                : std::clamp<int64_t>(static_cast<int64_t>(140.0 + dist * 0.08), 140, 220));
        anim.Duration(std::chrono::milliseconds(durationMs));
        auto ease = longJump
            ? compositor.CreateCubicBezierEasingFunction({0.42f, 0.0f}, {0.58f, 1.0f})
            : compositor.CreateCubicBezierEasingFunction({0.1f, 0.9f}, {0.2f, 1.0f});
        anim.InsertKeyFrame(
            1.0f,
            {static_cast<float>(destX - anchorOffsetX), static_cast<float>(destY - anchorOffsetY), 0.0f},
            ease);
        latestPositionRequest = tracker.TryUpdatePositionWithAnimation(anim);
        showBarsTemporarily();

        if (bounced) {
            scheduleSpringBounceBack(clampedX, clampedY);
        }
    }

    // MARK: - Pointer & Wheel Input

    void handleWheel(input::PointerRoutedEventArgs const &args) {
        if (inputDisabled) return;
        auto pt = args.GetCurrentPoint(*this);
        auto props = pt.Properties();
        int32_t delta = props.MouseWheelDelta();
        if (delta == 0) return;

        bool isHorizWheel = props.IsHorizontalMouseWheel();
        bool shiftHeld = (args.KeyModifiers() & winrt::Windows::System::VirtualKeyModifiers::Shift)
            != winrt::Windows::System::VirtualKeyModifiers::None;
        bool routeHorizontal = isHorizWheel
            || (shiftHeld && canScrollHorizontal())
            || (!canScrollVertical() && canScrollHorizontal());

        double lines = systemWheelScrollLines();
        double unitStep = (lines < 0.0)
            ? ((routeHorizontal ? viewportW : viewportH) * 0.85)
            : (lines * 36.0);
        double step = -(static_cast<double>(delta) / 120.0) * unitStep;

        auto now = std::chrono::steady_clock::now();
        bool recentWheel = wheelAnimating
            && std::chrono::duration_cast<std::chrono::milliseconds>(now - lastWheelTime).count() < 240;
        lastWheelTime = now;

        double baseX = recentWheel ? wheelTargetX : scrollX;
        double baseY = recentWheel ? wheelTargetY : scrollY;
        double nextX = baseX;
        double nextY = baseY;
        bool handled = false;

        if (routeHorizontal) {
            if (canScrollHorizontal() && (scrollableW() > 0.5 || canBounceHorizontal())) {
                nextX = baseX + step;
                handled = true;
            }
        } else if (canScrollVertical() && (scrollableH() > 0.5 || canBounceVertical())) {
            nextY = baseY + step;
            handled = true;
        }

        if (handled) {
            args.Handled(true);
            animateTo(nextX, nextY, true);
        }
    }

    BarHit hitTestScrollbars(winrt::Windows::Foundation::Point pos) const {
        if (hasVerticalBarPotentially() && pos.X >= static_cast<float>(viewportW) - 14.0f) {
            auto vm = computeVerticalBar();
            if (vm.shown && pos.Y >= vm.trackY && pos.Y <= vm.trackY + vm.trackH) {
                if (vm.showArrows && pos.Y <= vm.decY + 12.0f) return BarHit::VDecArrow;
                if (vm.showArrows && pos.Y >= vm.incY) return BarHit::VIncArrow;
                if (pos.Y >= vm.thumbY && pos.Y <= vm.thumbY + vm.thumbH) return BarHit::VThumb;
                return BarHit::VTrack;
            }
        }
        if (hasHorizontalBarPotentially() && pos.Y >= static_cast<float>(viewportH) - 14.0f) {
            auto hm = computeHorizontalBar();
            if (hm.shown && pos.X >= hm.trackX && pos.X <= hm.trackX + hm.trackW) {
                if (hm.showArrows && pos.X <= hm.decX + 12.0f) return BarHit::HDecArrow;
                if (hm.showArrows && pos.X >= hm.incX) return BarHit::HIncArrow;
                if (pos.X >= hm.thumbX && pos.X <= hm.thumbX + hm.thumbW) return BarHit::HThumb;
                return BarHit::HTrack;
            }
        }
        return BarHit::None;
    }

    void stepByArrow(int32_t dir) {
        constexpr double step = 48.0;
        switch (dir) {
        case 1: animateTo(scrollX, scrollY - step, false); break;
        case 2: animateTo(scrollX, scrollY + step, false); break;
        case 3: animateTo(scrollX - step, scrollY, false); break;
        case 4: animateTo(scrollX + step, scrollY, false); break;
        default: break;
        }
    }

    void startArrowRepeat(int32_t dir) {
        repeatingArrowDir = dir;
        stepByArrow(dir);
        auto dq = DispatcherQueue();
        if (!dq) return;
        if (!arrowRepeatTimer) {
            arrowRepeatTimer = dq.CreateTimer();
        }
        arrowRepeatTimer.Stop();
        arrowRepeatTimer.Interval(std::chrono::milliseconds(400));
        arrowRepeatTimer.IsRepeating(false);
        auto weak = get_weak();
        arrowRepeatTimer.Tick([weak](auto const &, auto const &) {
            auto self = weak.get();
            if (!self || self->repeatingArrowDir == 0) return;
            self->stepByArrow(self->repeatingArrowDir);
            self->arrowRepeatTimer.Interval(std::chrono::milliseconds(50));
            self->arrowRepeatTimer.IsRepeating(true);
            self->arrowRepeatTimer.Start();
        });
        arrowRepeatTimer.Start();
    }

    void stopArrowRepeat() {
        repeatingArrowDir = 0;
        if (arrowRepeatTimer) arrowRepeatTimer.Stop();
    }

    void handlePointerPressed(input::PointerRoutedEventArgs const &args) {
        if (inputDisabled) return;
        auto pt = args.GetCurrentPoint(*this);

        // Redirect touch manipulations directly to DWM InteractionTracker.
        if (args.Pointer().PointerDeviceType() == uiinput::PointerDeviceType::Touch && interactionSource) {
            try {
                interactionSource.TryRedirectForManipulation(pt);
            } catch (...) {}
            return;
        }

        if (!pt.Properties().IsLeftButtonPressed()) return;
        auto pos = pt.Position();
        auto hit = hitTestScrollbars(pos);
        if (hit == BarHit::None) return;

        pressedPart = hit;
        switch (hit) {
        case BarHit::VDecArrow:
            CapturePointer(args.Pointer());
            dragPointerId = args.Pointer().PointerId();
            startArrowRepeat(1);
            updateScrollbarColors();
            args.Handled(true);
            return;
        case BarHit::VIncArrow:
            CapturePointer(args.Pointer());
            dragPointerId = args.Pointer().PointerId();
            startArrowRepeat(2);
            updateScrollbarColors();
            args.Handled(true);
            return;
        case BarHit::HDecArrow:
            CapturePointer(args.Pointer());
            dragPointerId = args.Pointer().PointerId();
            startArrowRepeat(3);
            updateScrollbarColors();
            args.Handled(true);
            return;
        case BarHit::HIncArrow:
            CapturePointer(args.Pointer());
            dragPointerId = args.Pointer().PointerId();
            startArrowRepeat(4);
            updateScrollbarColors();
            args.Handled(true);
            return;
        case BarHit::VThumb:
            draggingV = true;
            dragPointerId = args.Pointer().PointerId();
            dragStartPointer = pos.Y;
            dragStartOffset = scrollY;
            CapturePointer(args.Pointer());
            callbacks.held(view, true);
            updateScrollbars();
            args.Handled(true);
            return;
        case BarHit::VTrack: {
            auto vm = computeVerticalBar();
            double frac = std::clamp(
                (pos.Y - vm.travelStart - vm.thumbH * 0.5) / std::max(1.0f, vm.travelLen - vm.thumbH),
                0.0, 1.0);
            double targetY = frac * scrollableH();
            int32_t corr = nextCorrelation++;
            pendingJump = corr;
            pendingX = scrollX;
            pendingY = targetY;
            callbacks.scrollPreparing(view, scrollX, targetY, corr);
            pendingJump = -1;
            setOffsetInternal(scrollX, targetY, true, true);
            pressedPart = BarHit::None;
            args.Handled(true);
            return;
        }
        case BarHit::HThumb:
            draggingH = true;
            dragPointerId = args.Pointer().PointerId();
            dragStartPointer = pos.X;
            dragStartOffset = scrollX;
            CapturePointer(args.Pointer());
            callbacks.held(view, true);
            updateScrollbars();
            args.Handled(true);
            return;
        case BarHit::HTrack: {
            auto hm = computeHorizontalBar();
            double frac = std::clamp(
                (pos.X - hm.travelStart - hm.thumbW * 0.5) / std::max(1.0f, hm.travelLen - hm.thumbW),
                0.0, 1.0);
            double targetX = frac * scrollableW();
            int32_t corr = nextCorrelation++;
            pendingJump = corr;
            pendingX = targetX;
            pendingY = scrollY;
            callbacks.scrollPreparing(view, targetX, scrollY, corr);
            pendingJump = -1;
            setOffsetInternal(targetX, scrollY, true, true);
            pressedPart = BarHit::None;
            args.Handled(true);
            return;
        }
        default:
            break;
        }
    }

    void handlePointerMoved(input::PointerRoutedEventArgs const &args) {
        auto pos = args.GetCurrentPoint(*this).Position();
        if (draggingV && args.Pointer().PointerId() == dragPointerId) {
            auto vm = computeVerticalBar();
            double travel = std::max(1.0, static_cast<double>(vm.travelLen - vm.thumbH));
            double nextY = dragStartOffset + (pos.Y - dragStartPointer) / travel * scrollableH();
            setOffsetInternal(scrollX, nextY, true, true);
            args.Handled(true);
            return;
        }
        if (draggingH && args.Pointer().PointerId() == dragPointerId) {
            auto hm = computeHorizontalBar();
            double travel = std::max(1.0, static_cast<double>(hm.travelLen - hm.thumbW));
            double nextX = dragStartOffset + (pos.X - dragStartPointer) / travel * scrollableW();
            setOffsetInternal(nextX, scrollY, true, true);
            args.Handled(true);
            return;
        }

        bool nearV = hasVerticalBarPotentially()
            && pos.X >= static_cast<float>(viewportW) - 14.0f
            && pos.Y >= static_cast<float>(insets.Top)
            && pos.Y <= static_cast<float>(viewportH - insets.Bottom);
        bool nearH = hasHorizontalBarPotentially()
            && pos.Y >= static_cast<float>(viewportH) - 14.0f
            && pos.X >= static_cast<float>(insets.Left)
            && pos.X <= static_cast<float>(viewportW - insets.Right);

        bool hoverChanged = (nearV != barsHoveringV) || (nearH != barsHoveringH);
        barsHoveringV = nearV;
        barsHoveringH = nearH;
        if (nearV || nearH) barsVisible = true;

        BarHit nextPart = (nearV || nearH) ? hitTestScrollbars(pos) : BarHit::None;
        bool partChanged = (nextPart != hoveredPart);
        hoveredPart = nextPart;

        if (hoverChanged) {
            updateScrollbars();
            if (!barsHoveringV && !barsHoveringH) scheduleBarAutoHide();
        } else if (partChanged) {
            updateScrollbarColors();
        }
    }

    void endDragAndArrowRepeat() {
        stopArrowRepeat();
        bool wasDragging = draggingV || draggingH;
        bool wasPressed = pressedPart != BarHit::None;
        draggingV = false;
        draggingH = false;
        pressedPart = BarHit::None;
        if (wasDragging) {
            callbacks.held(view, false);
        }
        if (wasDragging || wasPressed) {
            updateScrollbars();
            scheduleBarAutoHide();
        }
    }

    void handlePointerReleased(input::PointerRoutedEventArgs const &args) {
        if ((draggingV || draggingH || pressedPart != BarHit::None)
            && args.Pointer().PointerId() == dragPointerId) {
            ReleasePointerCapture(args.Pointer());
            endDragAndArrowRepeat();
            args.Handled(true);
        }
    }

    void flushPendingViewports() {
        if (!hasArrangedOnce) return;
        if (pendingViewports.empty()) return;
        auto queued = std::move(pendingViewports);
        pendingViewports.clear();
        for (auto const &entry : queued) {
            if (auto fe = entry.get()) {
                callbacks.scrolled(view, scrollX, scrollY);
                break;
            }
        }
    }

    // MARK: - SwiftUI-Aligned Measure & Arrange

    winrt::Windows::Foundation::Size MeasureOverride(winrt::Windows::Foundation::Size available) {
        float availW = std::isfinite(available.Width) ? std::max(0.0f, available.Width) : 1e6f;
        float availH = std::isfinite(available.Height) ? std::max(0.0f, available.Height) : 1e6f;
        float childW = availW;
        float childH = availH;
        if (orientation == 0 || orientation == 2) childH = INFINITY;
        if (orientation == 1 || orientation == 2) childW = INFINITY;
        if (!std::isfinite(available.Width)) childW = INFINITY;
        if (!std::isfinite(available.Height)) childH = INFINITY;

        float desiredW = 0.0f;
        float desiredH = 0.0f;
        if (content) {
            content.Measure({childW, childH});
            auto ds = content.DesiredSize();
            desiredW = std::isfinite(ds.Width) ? ds.Width : 0.0f;
            desiredH = std::isfinite(ds.Height) ? ds.Height : 0.0f;
        }
        if (barHost) barHost.Measure({0.0f, 0.0f});

        // Respect finite viewport allocation from WinUIScrollView (never shrink to a narrow child).
        float outW = (std::isfinite(available.Width) && availW > 0.0f) ? availW : desiredW;
        float outH = (std::isfinite(available.Height) && availH > 0.0f) ? availH : desiredH;
        return {outW, outH};
    }

    winrt::Windows::Foundation::Size ArrangeOverride(winrt::Windows::Foundation::Size final) {
        float w = std::max(0.0f, final.Width);
        float h = std::max(0.0f, final.Height);
        bool viewportChanged = std::abs(viewportW - w) > 0.1 || std::abs(viewportH - h) > 0.1;
        viewportW = w;
        viewportH = h;
        if (maskInput && viewportChanged) updateMaskInput();

        // Capture active scroll anchor (CanBeScrollAnchor) before re-arranging content.
        // Run even during wheel animations, touch drag, and inertia so lazy rows realizing
        // above the viewport while scrolling up from a bottom-anchored list never shift visible rows.
        // A synchronous visible-window fill can arrange the lazy child before
        // this panel snapshots its native anchor. That displacement precedes
        // (and is not included in) the delta across content.Arrange below.
        double priorDx = pendingAnchorShiftX;
        double priorDy = pendingAnchorShiftY;
        pendingAnchorShiftX = 0.0;
        pendingAnchorShiftY = 0.0;
        xaml::FrameworkElement trackedAnchor{nullptr};
        winrt::Windows::Foundation::Point anchorBefore{0.0f, 0.0f};
        if (content && hasArrangedOnce && (scrollX > 0.5 || scrollY > 0.5)
            && !registeredScrollAnchors().empty() && pendingJump < 0 && !programmaticAnimating) {
            auto &anchors = registeredScrollAnchors();
            double bestDist = 1e18;
            xaml::FrameworkElement fallbackAnchor{nullptr};
            winrt::Windows::Foundation::Point fallbackBefore{0.0f, 0.0f};
            double fallbackDist = 1e18;
            for (auto it = anchors.begin(); it != anchors.end(); ) {
                auto fe = it->second.get();
                if (!fe || !fe.CanBeScrollAnchor()) {
                    it = anchors.erase(it);
                    continue;
                }
                ++it;
                if (!fe.IsLoaded() || !isDescendantOf(fe, content)) continue;
                try {
                    auto pt = fe.TransformToVisual(content).TransformPoint({0.0f, 0.0f});
                    double ah = fe.ActualHeight();
                    double aw = fe.ActualWidth();
                    if (!std::isfinite(pt.X) || !std::isfinite(pt.Y)) continue;
                    double dist = (orientation == 1)
                        ? std::abs(static_cast<double>(pt.X) - scrollX)
                        : std::abs(static_cast<double>(pt.Y) - scrollY);
                    bool inY = (orientation == 1) || (pt.Y + ah > scrollY && pt.Y < scrollY + viewportH);
                    bool inX = (orientation == 0) || (pt.X + aw > scrollX && pt.X < scrollX + viewportW);
                    if (inX && inY) {
                        if (dist < bestDist) {
                            bestDist = dist;
                            trackedAnchor = fe;
                            anchorBefore = pt;
                        }
                    } else if (dist < fallbackDist) {
                        fallbackDist = dist;
                        fallbackAnchor = fe;
                        fallbackBefore = pt;
                    }
                } catch (...) {}
            }
            if (!trackedAnchor && fallbackAnchor) {
                trackedAnchor = fallbackAnchor;
                anchorBefore = fallbackBefore;
            }
        }

        double docW = w;
        double docH = h;
        if (content) {
            auto ds = content.DesiredSize();
            double dsW = std::isfinite(ds.Width) ? static_cast<double>(ds.Width) : 0.0;
            double dsH = std::isfinite(ds.Height) ? static_cast<double>(ds.Height) : 0.0;
            if (orientation == 0) {
                docW = w;
                docH = std::max<double>(h, dsH);
            } else if (orientation == 1) {
                docW = std::max<double>(w, dsW);
                docH = h;
            } else if (orientation == 2) {
                docW = std::max<double>(w, dsW);
                docH = std::max<double>(h, dsH);
            } else {
                docW = w;
                docH = h;
            }
            content.Arrange({0.0f, 0.0f, static_cast<float>(docW), static_cast<float>(docH)});
        }
        if (barHost) barHost.Arrange({0.0f, 0.0f, w, h});

        bool anchorShifted = false;
        double anchorDx = 0.0;
        double anchorDy = 0.0;
        // Re-check CanBeScrollAnchor() AFTER Arrange: WinUILazyView unregisters its
        // anchorStandIn before moving it to a different row so row-switch movement is
        // never mistaken for content displacement.
        if (trackedAnchor && trackedAnchor.CanBeScrollAnchor() && content && !programmaticAnimating) {
            try {
                auto anchorAfter = trackedAnchor.TransformToVisual(content).TransformPoint({0.0f, 0.0f});
                if (std::isfinite(anchorAfter.X) && std::isfinite(anchorAfter.Y)) {
                    double dx = static_cast<double>(anchorAfter.X) - static_cast<double>(anchorBefore.X);
                    double dy = static_cast<double>(anchorAfter.Y) - static_cast<double>(anchorBefore.Y);
                    if ((orientation == 1 || orientation == 2) && std::abs(dx) > 0.1) { anchorDx = dx; anchorShifted = true; }
                    if ((orientation == 0 || orientation == 2) && std::abs(dy) > 0.1) { anchorDy = dy; anchorShifted = true; }
                }
            } catch (...) {}
        }
        if (!anchorShifted && hasArrangedOnce && pendingJump < 0 && !programmaticAnimating
            && (scrollX > 0.5 || scrollY > 0.5)) {
            if ((orientation == 1 || orientation == 2) && std::abs(pendingAnchorShiftX) > 0.1) {
                anchorDx = pendingAnchorShiftX;
                anchorShifted = true;
            }
            if ((orientation == 0 || orientation == 2) && std::abs(pendingAnchorShiftY) > 0.1) {
                anchorDy = pendingAnchorShiftY;
                anchorShifted = true;
            }
        }
        pendingAnchorShiftX = 0.0;
        pendingAnchorShiftY = 0.0;

        if (hasArrangedOnce && pendingJump < 0 && !programmaticAnimating) {
            // Only newly published extent can absorb the previous pass's overflow.
            // Space opened by another wheel tick belongs to the user.
            if ((orientation == 1 || orientation == 2) && scrollX > 0.5)
                anchorDx += priorDx + std::min(anchorOverflowX, std::max(0.0, docW - extentW));
            if ((orientation == 0 || orientation == 2) && scrollY > 0.5)
                anchorDy += priorDy + std::min(anchorOverflowY, std::max(0.0, docH - extentH));
            anchorShifted = std::abs(anchorDx) > 0.1 || std::abs(anchorDy) > 0.1;
        }
        anchorOverflowX = 0.0;
        anchorOverflowY = 0.0;
        bool widthChanged = std::abs(docW - extentW) > 0.1;
        bool heightChanged = std::abs(docH - extentH) > 0.1;
        bool extentChanged = widthChanged || heightChanged;
        double baseX = scrollX;
        double baseY = scrollY;
        if (anchorShifted || extentChanged || viewportChanged) displayedScroll(baseX, baseY);
        extentW = docW;
        extentH = docH;
        hasArrangedOnce = true;

        ensureComposition();
        bindContentVisual();

        // Only reflow moves the origin. Range changes belong to tracker bounds,
        // not to the displacement of the anchored row.
        if (anchorShifted && tracker) {
            // A cold row can grow by more than the distance already scrolled
            // from the end, one Arrange before DesiredSize publishes that growth.
            if (!widthChanged && anchorDx > 0)
                anchorOverflowX = std::max(0.0, anchorDx - (scrollableW() - baseX));
            if (!heightChanged && anchorDy > 0)
                anchorOverflowY = std::max(0.0, anchorDy - (scrollableH() - baseY));
            anchorDx = std::clamp(anchorDx, -baseX, std::max(0.0, scrollableW() - baseX));
            anchorDy = std::clamp(anchorDy, -baseY, std::max(0.0, scrollableH() - baseY));
            anchorOffsetX += anchorDx;
            anchorOffsetY += anchorDy;
            syncAnchorProps();
        }
        syncTrackerBounds();
        if (wheelAnimating) {
            wheelTargetX = std::clamp(wheelTargetX + anchorDx, 0.0, scrollableW());
            wheelTargetY = std::clamp(wheelTargetY + anchorDy, 0.0, scrollableH());
        }
        if (hasFlight) {
            flightX = std::clamp(flightX + anchorDx, 0.0, scrollableW());
            flightY = std::clamp(flightY + anchorDy, 0.0, scrollableH());
        }
        double nextX = std::clamp(baseX + anchorDx, 0.0, scrollableW());
        double nextY = std::clamp(baseY + anchorDy, 0.0, scrollableH());
        bool offsetChanged = std::abs(nextX - scrollX) > 1e-4 || std::abs(nextY - scrollY) > 1e-4;
        scrollX = nextX;
        scrollY = nextY;
        updateScrollbars();

        if (extentChanged || offsetChanged || viewportChanged) {
            notifyObservers();
        }
        if (offsetChanged) {
            callbacks.scrolled(view, scrollX, scrollY);
        }
        if (!pendingViewports.empty()) {
            flushPendingViewports();
        }

        // Fire layoutWatchCallback ONLY when viewport or extent actually changed (never on no-op Arrange).
        if (layoutWatchCallback) {
            bool watchedChanged = !hasWatchedOnce
                || std::abs(lastWatchedViewportW - viewportW) > 0.1
                || std::abs(lastWatchedViewportH - viewportH) > 0.1
                || std::abs(lastWatchedExtentW - extentW) > 0.1
                || std::abs(lastWatchedExtentH - extentH) > 0.1;
            if (watchedChanged) {
                hasWatchedOnce = true;
                lastWatchedViewportW = viewportW;
                lastWatchedViewportH = viewportH;
                lastWatchedExtentW = extentW;
                lastWatchedExtentH = extentH;
                layoutWatchCallback(layoutWatchView);
            }
        }
        flushPendingViewports();
        return final;
    }

    void setContentElement(xaml::UIElement const &next) {
        if (content == next) return;
        if (content) {
            uint32_t idx = 0;
            if (Children().IndexOf(content, idx)) Children().RemoveAt(idx);
            if (contentTranslationBound) {
                try {
                    content.Translation({0.0f, 0.0f, 0.0f});
                } catch (...) {}
                contentTranslationBound = false;
            }
        }
        content = next;
        if (content) {
            if (auto parent = media::VisualTreeHelper::GetParent(content).try_as<controls::Panel>()) {
                uint32_t pi = 0;
                if (parent.Children().IndexOf(content, pi)) parent.Children().RemoveAt(pi);
            }
            Children().InsertAt(0, content);
            bindContentVisual();
        }
        InvalidateMeasure();
        InvalidateArrange();
    }
};

void DirectScrollTrackerOwner::CustomAnimationStateEntered(
    interactions::InteractionTracker const &,
    interactions::InteractionTrackerCustomAnimationStateEnteredArgs const &
) {
    if (owner) owner->onTrackerCustomAnimationEntered();
}

void DirectScrollTrackerOwner::IdleStateEntered(
    interactions::InteractionTracker const &,
    interactions::InteractionTrackerIdleStateEnteredArgs const &
) {
    if (owner) owner->onTrackerIdleEntered();
}

void DirectScrollTrackerOwner::InertiaStateEntered(
    interactions::InteractionTracker const &,
    interactions::InteractionTrackerInertiaStateEnteredArgs const &args
) {
    if (owner) {
        auto mrp = args.ModifiedRestingPosition();
        auto resting = mrp ? mrp.Value() : args.NaturalRestingPosition();
        owner->onTrackerInertiaEntered(resting);
    }
}

void DirectScrollTrackerOwner::InteractingStateEntered(
    interactions::InteractionTracker const &,
    interactions::InteractionTrackerInteractingStateEnteredArgs const &
) {
    if (owner) owner->onTrackerInteractingEntered();
}

void DirectScrollTrackerOwner::RequestIgnored(
    interactions::InteractionTracker const &,
    interactions::InteractionTrackerRequestIgnoredArgs const &
) {}

void DirectScrollTrackerOwner::ValuesChanged(
    interactions::InteractionTracker const &,
    interactions::InteractionTrackerValuesChangedArgs const &args
) {
    if (owner) {
        // Commands publish their destinations synchronously. An older acknowledgement
        // must not rewind a newer command. Direct manipulation has request ID zero.
        auto request = args.RequestId();
        if (request > 0 && request < owner->latestPositionRequest) return;
        auto pos = args.Position();
        owner->onTrackerValuesChanged(pos.x, pos.y);
    }
}

DirectScrollPanel *tryDirectScroll(xaml::DependencyObject const &obj) {
    if (!obj) return nullptr;
    auto overrides = obj.try_as<xaml::IFrameworkElementOverrides>();
    if (!overrides) return nullptr;
    auto &map = liveDirectScrollers();
    auto it = map.find(winrt::get_abi(overrides));
    return it == map.end() ? nullptr : it->second;
}

DirectScrollPanel *requireDirectScroll(SwiftOmniUIObjectRef handle) {
    auto *sp = tryDirectScroll(borrow<controls::Panel>(handle));
    if (!sp) throw winrt::hresult_invalid_argument();
    return sp;
}

// Viewport computation relative to sp.content. During a live gesture the
// rectangle uses the compositor tracker position, not the last UI-thread
// ValuesChanged copy, so lazy realization follows the displayed window.
SwiftOmniUIViewportStatus computeViewport(
    DirectScrollPanel &sp, xaml::FrameworkElement const &element, double *out
) {
    if (!sp.hasArrangedOnce) {
        return SwiftOmniUIViewportNotReady;
    }
    if (sp.orientation == 0 && sp.viewportH <= 0.0) {
        return SwiftOmniUIViewportNotReady;
    }
    if (sp.orientation == 1 && sp.viewportW <= 0.0) {
        return SwiftOmniUIViewportNotReady;
    }
    if (sp.orientation == 2 && (sp.viewportW <= 0.0 || sp.viewportH <= 0.0)) {
        return SwiftOmniUIViewportNotReady;
    }
    if (!sp.content || !isDescendantOf(element, sp.content)) {
        return SwiftOmniUIViewportNotReady;
    }

    double x0 = 0.0, y0 = 0.0, x1 = 0.0, y1 = 0.0;
    double originX = 0.0, originY = 0.0;
    double scrollX = 0.0, scrollY = 0.0;
    sp.displayedScroll(scrollX, scrollY);

    if (element == sp.content) {
        x0 = scrollX;
        y0 = scrollY;
        x1 = scrollX + sp.viewportW;
        y1 = scrollY + sp.viewportH;
        originX = -scrollX;
        originY = -scrollY;
    } else {
        // Transform the exact logical viewport rect in sp.content space into element's local space.
        // sp.content and element share sp.content's scroll Translation so contentToElem cancels it out.
        try {
            auto contentToElem = sp.content.TransformToVisual(element);
            auto r = contentToElem.TransformBounds({
                static_cast<float>(scrollX), static_cast<float>(scrollY),
                static_cast<float>(sp.viewportW), static_cast<float>(sp.viewportH)
            });
            x0 = r.X;
            y0 = r.Y;
            x1 = r.X + r.Width;
            y1 = r.Y + r.Height;

            auto elemInContent = element.TransformToVisual(sp.content).TransformPoint({0.0f, 0.0f});
            originX = static_cast<double>(elemInContent.X) - scrollX;
            originY = static_cast<double>(elemInContent.Y) - scrollY;
        } catch (...) {
            return SwiftOmniUIViewportNotReady;
        }
    }

    // Intersect with any ancestor scrollers (also using exact algebraic coordinates for DirectScrollPanel).
    IInspectable projected = sp;
    auto selfEl = projected.as<xaml::FrameworkElement>();
    for (auto at = media::VisualTreeHelper::GetParent(selfEl); at; at = media::VisualTreeHelper::GetParent(at)) {
        auto fe = at.try_as<xaml::FrameworkElement>();
        if (!fe) continue;
        if (auto *anc = tryDirectScroll(fe)) {
            if (anc->content && anc->hasArrangedOnce && anc->viewportW > 0.0 && anc->viewportH > 0.0) {
                double ancScrollX = 0.0, ancScrollY = 0.0;
                anc->displayedScroll(ancScrollX, ancScrollY);
                auto ancRect = anc->content.TransformToVisual(element).TransformBounds({
                    static_cast<float>(ancScrollX), static_cast<float>(ancScrollY),
                    static_cast<float>(anc->viewportW), static_cast<float>(anc->viewportH)
                });
                x0 = std::max<double>(x0, ancRect.X);
                y0 = std::max<double>(y0, ancRect.Y);
                x1 = std::min<double>(x1, ancRect.X + ancRect.Width);
                y1 = std::min<double>(y1, ancRect.Y + ancRect.Height);
            }
        } else if (fe.try_as<controls::ScrollView>()) {
            auto ar = fe.TransformToVisual(element).TransformBounds(
                {0.0f, 0.0f, static_cast<float>(fe.ActualWidth()), static_cast<float>(fe.ActualHeight())});
            x0 = std::max<double>(x0, ar.X);
            y0 = std::max<double>(y0, ar.Y);
            x1 = std::min<double>(x1, ar.X + ar.Width);
            y1 = std::min<double>(y1, ar.Y + ar.Height);
        }
    }

    double values[6] = {
        x0, y0, std::max(0.0, x1 - x0), std::max(0.0, y1 - y0),
        originX, originY
    };
    for (double v : values) {
        if (!std::isfinite(v)) return SwiftOmniUIViewportNotReady;
    }
    std::copy(std::begin(values), std::end(values), out);
    return SwiftOmniUIViewportReady;
}

} // namespace

// MARK: - C++ Internal DirectScroll Helpers

bool swiftomniui::isDirectScrollPanel(xaml::DependencyObject const &obj) {
    return tryDirectScroll(obj) != nullptr;
}

std::pair<double, double> swiftomniui::directScrollOffset(xaml::DependencyObject const &obj) {
    if (auto *sp = tryDirectScroll(obj)) return {sp->scrollX, sp->scrollY};
    return {0.0, 0.0};
}

std::pair<double, double> swiftomniui::directScrollScrollable(xaml::DependencyObject const &obj) {
    if (auto *sp = tryDirectScroll(obj)) return {sp->scrollableW(), sp->scrollableH()};
    return {0.0, 0.0};
}

std::pair<double, double> swiftomniui::directScrollViewportSize(xaml::DependencyObject const &obj) {
    if (auto *sp = tryDirectScroll(obj)) return {sp->viewportW, sp->viewportH};
    return {0.0, 0.0};
}

xaml::UIElement swiftomniui::directScrollContent(xaml::DependencyObject const &obj) {
    if (auto *sp = tryDirectScroll(obj)) return sp->content;
    return nullptr;
}

void swiftomniui::directScrollSetContent(xaml::DependencyObject const &obj, xaml::UIElement const &content) {
    if (auto *sp = tryDirectScroll(obj)) sp->setContentElement(content);
}

void swiftomniui::directScrollMoveBy(xaml::DependencyObject const &obj, double dx, double dy) {
    if (auto *sp = tryDirectScroll(obj)) {
        sp->setOffsetInternal(sp->scrollX + dx, sp->scrollY + dy, true, true);
    }
}

void swiftomniui::directScrollSetInsets(xaml::DependencyObject const &obj, xaml::Thickness const &insets) {
    if (auto *sp = tryDirectScroll(obj)) {
        sp->insets = insets;
        sp->updateScrollbars();
    }
}

xaml::Thickness swiftomniui::directScrollInsets(xaml::DependencyObject const &obj) {
    if (auto *sp = tryDirectScroll(obj)) return sp->insets;
    return {};
}

composition::CompositionPropertySet swiftomniui::directScrollExpressionSource(xaml::DependencyObject const &obj) {
    if (auto *sp = tryDirectScroll(obj)) {
        sp->ensureComposition();
        return sp->exprSource;
    }
    return nullptr;
}

void swiftomniui::directScrollObserveChanged(xaml::DependencyObject const &obj, std::function<void()> onChange) {
    if (auto *sp = tryDirectScroll(obj)) {
        sp->changeObservers.push_back(std::move(onChange));
    }
}

std::optional<std::string> swiftomniui::readDirectScrollPanel(xaml::DependencyObject const &obj, std::string_view what) {
    auto *sp = tryDirectScroll(obj);
    if (!sp) return std::nullopt;
    auto flag = [](bool on) -> std::string { return on ? "1" : "0"; };
    auto num = [](int32_t v) -> std::string { return std::to_string(v); };
    if (what == "verticalBar") return num(sp->verticalBar);
    if (what == "horizontalBar") return num(sp->horizontalBar);
    if (what == "scrollViewVerticalBar" || what == "scrollViewHorizontalBar") {
        bool vert = (what == "scrollViewVerticalBar");
        bool axisEnabled = vert ? (sp->orientation == 0 || sp->orientation == 2)
                                : (sp->orientation == 1 || sp->orientation == 2);
        int32_t bar = axisEnabled ? (vert ? sp->verticalBar : sp->horizontalBar) : 2;
        switch (bar) {
            case 1: return "visible";
            case 2: return "hidden";
            default: return "automatic";
        }
    }
    if (what == "verticalMode") return num(sp->verticalMode);
    if (what == "horizontalMode") return num(sp->horizontalMode);
    if (what == "scrollMaskInput") {
        return flag(sp->maskInput && sp->maskInput.Parent() && sp->interactionSource
            && sp->interactionSource.Source() == sp->maskInput && sp->maskInput.IsHitTestVisible()
            && sp->maskInput.Size().x == float(sp->viewportW) && sp->maskInput.Size().y == float(sp->viewportH));
    }
    if (what == "scrollInputDisabled") return flag(sp->inputDisabled);
    if (what == "scrollComputedModes") {
        return flag(sp->canScrollHorizontal()) + flag(sp->canScrollVertical());
    }
    if (what == "scrollContentOrientation") {
        switch (sp->orientation) {
            case 0: return "vertical";
            case 1: return "horizontal";
            default: return "verticalAndHorizontal";
        }
    }
    return std::nullopt;
}

// MARK: - C ABI Exports

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_scroller_make(int64_t view) {
    try {
        auto impl = winrt::make_self<DirectScrollPanel>(view);
        auto panel = impl.as<controls::Panel>();
        auto overrides = panel.as<xaml::IFrameworkElementOverrides>();
        void *key = winrt::get_abi(overrides);
        impl->registeredKey = key;
        liveDirectScrollers()[key] = impl.get();
        return detach(panel);
    } catch (...) {
        report("making a direct scroll panel");
        return nullptr;
    }
}

extern "C" void swiftomniui_winui_scroller_set(
    SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef content, int32_t orientation,
    int32_t verticalBar, int32_t horizontalBar
) {
    try {
        auto *sp = requireDirectScroll(handle);
        bool layoutChanged = (sp->orientation != orientation);
        sp->orientation = orientation;
        sp->verticalBar = verticalBar;
        sp->horizontalBar = horizontalBar;
        auto nextContent = content ? as<xaml::UIElement>(content) : xaml::UIElement{nullptr};
        sp->setContentElement(nextContent);
        sp->syncInteractionModes();
        sp->updateScrollbars();
        if (layoutChanged) {
            sp->InvalidateMeasure();
            sp->InvalidateArrange();
        }
    } catch (...) {
        report("configuring a direct scroll panel");
    }
}

extern "C" void swiftomniui_winui_scroller_modes(
    SwiftOmniUIObjectRef handle, int32_t verticalMode, int32_t horizontalMode, bool inputDisabled
) {
    try {
        auto *sp = requireDirectScroll(handle);
        sp->verticalMode = verticalMode;
        sp->horizontalMode = horizontalMode;
        sp->inputDisabled = inputDisabled;
        if (sp->maskInput) sp->maskInput.IsHitTestVisible(!inputDisabled && sp->IsHitTestVisible());
        sp->syncInteractionModes();
    } catch (...) {
        report("setting direct scroll modes");
    }
}

extern "C" void swiftomniui_winui_scroller_invalidate_presenter(SwiftOmniUIObjectRef handle) {
    try {
        auto *sp = requireDirectScroll(handle);
        sp->InvalidateMeasure();
    } catch (...) {
        report("invalidating a direct scroller");
    }
}

extern "C" void swiftomniui_winui_scroller_read_modes(SwiftOmniUIObjectRef handle, int32_t *modes) {
    try {
        auto *sp = requireDirectScroll(handle);
        modes[0] = sp->verticalMode;
        modes[1] = sp->horizontalMode;
    } catch (...) {
        report("reading direct scroll modes");
    }
}

extern "C" void swiftomniui_winui_scroller_snap_stride(SwiftOmniUIObjectRef handle, double x, double y) {
    try {
        auto *sp = requireDirectScroll(handle);
        sp->snapStride = {std::isfinite(x) ? x : 0.0, std::isfinite(y) ? y : 0.0};
        sp->syncSnapModifiers();
    } catch (...) {
        report("setting direct scroll snap stride");
    }
}

extern "C" bool swiftomniui_winui_scroller_request_snapped(SwiftOmniUIObjectRef handle, double x, double y) {
    try {
        auto *sp = requireDirectScroll(handle);
        double sx = sp->snapValue(x, sp->snapStride[0], sp->scrollableW());
        double sy = sp->snapValue(y, sp->snapStride[1], sp->scrollableH());
        sp->setOffsetInternal(sx, sy, true, true);
        return true;
    } catch (...) {
        report("requesting snapped direct scroll");
        return false;
    }
}

extern "C" void swiftomniui_winui_scroller_move(SwiftOmniUIObjectRef handle, double x, double y, bool animated) {
    try {
        auto *sp = requireDirectScroll(handle);
        if (animated) {
            sp->animateTo(x, y, false);
        } else {
            sp->setOffsetInternal(x, y, true, false);
        }
    } catch (...) {
        report("moving a direct scroller");
    }
}

extern "C" bool swiftomniui_winui_scroller_jump_pending(SwiftOmniUIObjectRef handle) {
    return swiftomniui_winui_scroller_pending_jump_id(handle) >= 0;
}

extern "C" int32_t swiftomniui_winui_scroller_pending_jump_id(SwiftOmniUIObjectRef handle) {
    try {
        auto *sp = requireDirectScroll(handle);
        return sp->pendingJump;
    } catch (...) {
        report("reading pending direct scroll jump");
        return -1;
    }
}

extern "C" bool swiftomniui_winui_scroller_request_from_controller(
    SwiftOmniUIObjectRef handle, bool horizontal, double value, bool relative, bool animated
) {
    try {
        auto *sp = requireDirectScroll(handle);
        double targetX = sp->scrollX;
        double targetY = sp->scrollY;
        if (horizontal) targetX = relative ? targetX + value : value;
        else targetY = relative ? targetY + value : value;
        targetX = std::clamp(targetX, 0.0, sp->scrollableW());
        targetY = std::clamp(targetY, 0.0, sp->scrollableH());
        if (!animated) {
            int32_t corr = sp->nextCorrelation++;
            sp->pendingJump = corr;
            sp->pendingX = targetX;
            sp->pendingY = targetY;
            callbacks.scrollPreparing(sp->view, targetX, targetY, corr);
            sp->pendingJump = -1;
            sp->setOffsetInternal(targetX, targetY, true, true);
        } else {
            sp->animateTo(targetX, targetY, false);
        }
        return true;
    } catch (...) {
        report("requesting controller scroll on direct scroller");
        return false;
    }
}

extern "C" void swiftomniui_winui_scroller_anchor(SwiftOmniUIObjectRef element, bool enabled) {
    try {
        auto ui = as<xaml::UIElement>(element);
        ui.CanBeScrollAnchor(enabled);
        if (auto fe = ui.try_as<xaml::FrameworkElement>()) {
            void *key = winrt::get_abi(fe);
            if (enabled) {
                registeredScrollAnchors()[key] = winrt::make_weak(fe);
            } else {
                registeredScrollAnchors().erase(key);
            }
        }
    } catch (...) {
        report("registering a scroll anchor");
    }
}

extern "C" void swiftomniui_winui_scroller_invalidate_anchor_layout(SwiftOmniUIObjectRef handle) {
    try {
        auto *sp = requireDirectScroll(handle);
        sp->InvalidateArrange();
    } catch (...) {
        report("invalidating direct scroller anchor layout");
    }
}

extern "C" void swiftomniui_winui_scroller_compensate_anchor(SwiftOmniUIObjectRef handle, double dx, double dy) {
    try {
        auto *sp = requireDirectScroll(handle);
        if (std::isfinite(dx)) sp->pendingAnchorShiftX += dx;
        if (std::isfinite(dy)) sp->pendingAnchorShiftY += dy;
    } catch (...) {
        report("compensating direct scroller anchor shift");
    }
}

extern "C" void swiftomniui_winui_scroller_place_for(
    SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef descendant, double anchorX, double anchorY,
    int32_t *found, double *place
) {
    try {
        auto *sp = requireDirectScroll(handle);
        auto element = as<xaml::FrameworkElement>(descendant);
        double vp[6]{};
        if (!element || !sp->content || computeViewport(*sp, element, vp) != SwiftOmniUIViewportReady) {
            *found = 0;
            return;
        }
        auto bounds = element.TransformToVisual(sp->content).TransformBounds(
            winrt::Windows::Foundation::Rect(
                0, 0, static_cast<float>(element.ActualWidth()), static_cast<float>(element.ActualHeight())));

        auto nearest = [](double start, double length, double room, double now) {
            if (length > room) return start + length - room;
            if (start >= now && start + length <= now + room) return now;
            return start + length > now + room ? start + length - room : start;
        };

        double x = sp->scrollX;
        double y = sp->scrollY;
        if ((sp->orientation == 1 || sp->orientation == 2) && sp->scrollableW() > 0.0) {
            double room = std::max(0.0, sp->viewportW - sp->insets.Left - sp->insets.Right);
            x = std::isnan(anchorX)
                ? nearest(bounds.X - sp->insets.Left, bounds.Width, room, x)
                : bounds.X - sp->insets.Left + anchorX * bounds.Width - anchorX * room;
        }
        if ((sp->orientation == 0 || sp->orientation == 2) && sp->scrollableH() > 0.0) {
            double room = std::max(0.0, sp->viewportH - sp->insets.Top - sp->insets.Bottom);
            y = std::isnan(anchorY)
                ? nearest(bounds.Y - sp->insets.Top, bounds.Height, room, y)
                : bounds.Y - sp->insets.Top + anchorY * bounds.Height - anchorY * room;
        }
        place[0] = std::clamp(x, 0.0, sp->scrollableW());
        place[1] = std::clamp(y, 0.0, sp->scrollableH());
        *found = 1;
    } catch (...) {
        report("placing for a descendant in direct scroller");
        *found = 0;
    }
}

extern "C" void swiftomniui_winui_scroller_offset(SwiftOmniUIObjectRef handle, double *offset) {
    try {
        auto *sp = requireDirectScroll(handle);
        double scrollX = 0.0, scrollY = 0.0;
        sp->displayedScroll(scrollX, scrollY);
        offset[0] = scrollX;
        offset[1] = scrollY;
        offset[2] = sp->scrollableW();
        offset[3] = sp->scrollableH();
    } catch (...) {
        report("reading a direct scroller offset");
    }
}

extern "C" void swiftomniui_winui_scroller_watch_layout(
    SwiftOmniUIObjectRef handle, int64_t view, void (*callback)(int64_t)
) {
    try {
        auto *sp = requireDirectScroll(handle);
        sp->layoutWatchView = view;
        sp->layoutWatchCallback = callback;
        sp->hasWatchedOnce = false;
        if (callback && sp->hasArrangedOnce) {
            auto dq = sp->DispatcherQueue();
            if (dq) {
                auto weak = winrt::make_weak(borrow<xaml::FrameworkElement>(handle));
                dq.TryEnqueue([weak, view, callback]() {
                    if (auto strong = weak.get()) {
                        if (auto *live = tryDirectScroll(strong); live && live->layoutWatchCallback == callback) {
                            live->hasWatchedOnce = true;
                            callback(view);
                        }
                    }
                });
            }
        }
    } catch (...) {
        report("watching direct scroller layout");
    }
}

extern "C" void swiftomniui_winui_scroller_insets(
    SwiftOmniUIObjectRef handle, double top, double right, double bottom, double left
) {
    try {
        auto *sp = requireDirectScroll(handle);
        auto region = xaml::Thickness{left, top, right, bottom};
        if (std::abs(sp->insets.Left - region.Left) < 0.01
            && std::abs(sp->insets.Top - region.Top) < 0.01
            && std::abs(sp->insets.Right - region.Right) < 0.01
            && std::abs(sp->insets.Bottom - region.Bottom) < 0.01) {
            return;
        }
        sp->insets = region;
        sp->updateScrollbars();
        IInspectable projected = *sp;
        auto selfEl = projected.as<xaml::FrameworkElement>();
        registerAcrylicScroller(selfEl);
        updateAcrylicScroller(selfEl, region);
    } catch (...) {
        report("insetting direct scroller bars");
    }
}

extern "C" bool swiftomniui_winui_scroller_anchor_viewport(
    SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef descendant, double *viewport
) {
    try {
        auto *sp = requireDirectScroll(handle);
        auto element = as<xaml::FrameworkElement>(descendant);
        if (!sp->content || !element.IsLoaded() || !isDescendantOf(element, sp->content)) return false;
        if (sp->viewportW <= 0.0 || sp->viewportH <= 0.0) return false;
        double scrollX = 0.0, scrollY = 0.0;
        sp->displayedScroll(scrollX, scrollY);
        if (element == sp->content) {
            viewport[0] = scrollX;
            viewport[1] = scrollY;
            viewport[2] = sp->viewportW;
            viewport[3] = sp->viewportH;
            return true;
        }
        auto rect = sp->content.TransformToVisual(element).TransformBounds({
            static_cast<float>(scrollX), static_cast<float>(scrollY),
            static_cast<float>(sp->viewportW), static_cast<float>(sp->viewportH)
        });
        double values[]{rect.X, rect.Y, rect.Width, rect.Height};
        for (double v : values) if (!std::isfinite(v)) return false;
        std::copy(std::begin(values), std::end(values), viewport);
        return true;
    } catch (...) {
        report("reading direct scroller anchor viewport");
        return false;
    }
}

extern "C" SwiftOmniUIViewportStatus swiftomniui_winui_scroller_viewport(
    SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef descendant, double *viewport
) {
    try {
        auto *sp = requireDirectScroll(handle);
        auto element = as<xaml::FrameworkElement>(descendant);
        auto status = computeViewport(*sp, element, viewport);
        if (status == SwiftOmniUIViewportNotReady && element) {
            sp->pendingViewports.push_back(winrt::make_weak(element));
        }
        return status;
    } catch (...) {
        report("reading direct scroller viewport");
        return SwiftOmniUIViewportFailed;
    }
}
