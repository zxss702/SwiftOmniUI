// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// The panel every SwiftOmniUI layout is: WinUI asks it to measure and arrange, and
// the host answers with the core's arithmetic.
// Design: docs/design/platforms/winui/layout.md#a-layout-is-a-panel

#include "Relay.h"
#include <winrt/Microsoft.UI.Dispatching.h>
#include "DisplayLayer.h"
#include "DirectScroll.h"
#include "AcrylicSurface.h"

#include <algorithm>
#include <unordered_set>
#include <memory>
#include <optional>
#include <vector>

#include <winrt/Microsoft.UI.Composition.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Provider.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>
#include <winrt/Microsoft.UI.Xaml.Media.Animation.h>
#include <winrt/Microsoft.UI.Xaml.Navigation.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Windows.UI.Xaml.Interop.h>

using namespace swiftomniui;
namespace swiftomniui { void arrangePopoverProxies(controls::Panel const &owner); }
using winrt::Windows::Foundation::Size;
namespace peers = winrt::Microsoft::UI::Xaml::Automation::Peers;
namespace provider = winrt::Microsoft::UI::Xaml::Automation::Provider;
namespace composition = winrt::Microsoft::UI::Composition;
namespace input = winrt::Microsoft::UI::Xaml::Input;
using winrt::Windows::Foundation::Rect;

namespace {
    // Preserve the control handle and native input identity while allocating
    // its viewport beyond the safe layout slot, as SOUI ScrollView does.
    struct HostedViewport : controls::PanelT<HostedViewport> {
        xaml::FrameworkElement control;
        bool isScroller = false;
        xaml::Thickness outsets{};
        Size lastArranged{0, 0};
        bool hasArranged = false;
        Size lastAvailable{0, 0};
        bool hasAvailable = false;
        bool arrangedSinceLastMeasure = false;
        Size lastMeasuredRoom{-1, -1};
        bool measuredInPass = false;
        controls::Grid sharp{nullptr};
        controls::Border surface{nullptr};
        ViewportAcrylic material;
        explicit HostedViewport(xaml::FrameworkElement const &element)
            : control(element),
              isScroller(isDirectScrollPanel(element)
                         || static_cast<bool>(element.try_as<controls::ScrollView>())
                         || static_cast<bool>(element.try_as<controls::ScrollViewer>())) {
            UseLayoutRounding(false);
            Tag(winrt::box_value(L"acrylicViewport"));
            surface = controls::Border();
            surface.IsHitTestVisible(false);
            surface.UseLayoutRounding(false);
            sharp = controls::Grid();
            sharp.UseLayoutRounding(false);
            sharp.Children().Append(control);
            // Keep scrolling content live. The overlay redirects the control, outside the grid clip.
            Children().Append(sharp);
            Children().Append(surface);
            Loaded([this](auto const &, auto const &) {
                material.requestsChanged = true;
                markAcrylicMaterialDirty();
                acrylicStructureChanged(control);
                if (!material.requests.empty()) {
                    try { material.paint(control, sharp, surface); }
                    catch (...) { report("painting the loaded scroll-edge blur"); }
                }
                scheduleAcrylicMaterialCommit(control);
            });
            Unloaded([this](auto const &, auto const &) {
                // A restack can deliver Unloaded after the same viewport has
                // already loaded again. Keep the live blur in that case.
                if (IsLoaded()) return;
                hasArranged = false;
                lastArranged = {0, 0};
                hasAvailable = false;
                lastAvailable = {0, 0};
                arrangedSinceLastMeasure = false;
                lastMeasuredRoom = {-1, -1};
                measuredInPass = false;
                material.requests.clear();
                material.clear(sharp, surface);
            });
            ActualThemeChanged([this](auto const &, auto const &) {
                if (!material.requests.empty() && IsLoaded()) {
                    try { material.paint(control, sharp, surface); }
                    catch (...) { report("updating the toolbar material theme"); }
                }
            });
            registerAcrylicScroller(control);
        }
        Size MeasureOverride(Size available) {
            float baseW = 0.0f;
            float baseH = 0.0f;
            if (isScroller) {
                const bool finite = std::isfinite(available.Width) && std::isfinite(available.Height);
                if (finite) {
                    // During a travelling animation, the parent's Measure keeps proposing
                    // the destination (`available == lastAvailable`) while Arrange supplies
                    // the animated slot (`lastArranged`). Reusing `lastArranged` when the
                    // destination proposal repeats after an Arrange at a different size
                    // prevents oscillating between the two. During normal resize, Measure
                    // prepares the new slot upfront so Arrange does not re-measure and
                    // force a second XAML layout pass.
                    if (hasArranged && hasAvailable && arrangedSinceLastMeasure
                        && available.Width == lastAvailable.Width && available.Height == lastAvailable.Height
                        && (lastArranged.Width != available.Width || lastArranged.Height != available.Height)) {
                        baseW = lastArranged.Width;
                        baseH = lastArranged.Height;
                    } else {
                        baseW = available.Width;
                        baseH = available.Height;
                    }
                    lastAvailable = available;
                    hasAvailable = true;
                    arrangedSinceLastMeasure = false;
                } else {
                    baseW = hasArranged ? lastArranged.Width
                        : (std::isfinite(available.Width) ? available.Width : 0.0f);
                    baseH = hasArranged ? lastArranged.Height
                        : (std::isfinite(available.Height) ? available.Height : 0.0f);
                }
            } else {
                baseW = hasArranged ? lastArranged.Width
                    : (std::isfinite(available.Width) ? available.Width : 0.0f);
                baseH = hasArranged ? lastArranged.Height
                    : (std::isfinite(available.Height) ? available.Height : 0.0f);
            }
            if (hasArranged || (baseW > 0 && baseH > 0)) {
                const Size room{
                    static_cast<float>(std::max(0.0, static_cast<double>(baseW) + outsets.Left + outsets.Right)),
                    static_cast<float>(std::max(0.0, static_cast<double>(baseH) + outsets.Top + outsets.Bottom))};
                for (auto const &child : Children()) {
                    child.Measure(room);
                }
                lastMeasuredRoom = room;
                measuredInPass = true;
            }
            return {0, 0};
        }
        Size ArrangeOverride(Size final) {
            hasArranged = true;
            lastArranged = final;
            arrangedSinceLastMeasure = true;
            const Size room{
                static_cast<float>(std::max(0.0, static_cast<double>(final.Width) + outsets.Left + outsets.Right)),
                static_cast<float>(std::max(0.0, static_cast<double>(final.Height) + outsets.Top + outsets.Bottom))};
            const Rect frame{static_cast<float>(-outsets.Left), static_cast<float>(-outsets.Top), room.Width, room.Height};
            const bool needsMeasure = !isScroller || !measuredInPass
                || lastMeasuredRoom.Width != room.Width || lastMeasuredRoom.Height != room.Height;
            measuredInPass = false;
            for (auto const &child : Children()) {
                if (needsMeasure) child.Measure(room);
                child.Arrange(frame);
            }
            if (needsMeasure) lastMeasuredRoom = room;
            if (sharp && !material.requests.empty()) {
                try { material.paint(control, sharp, surface); }
                catch (...) { report("resizing the scroll-edge blur"); }
            }
            return final;
        }
    };

    struct SwiftOmniUIPanel;

    // Use projected equality for every native child comparison. An unchanged
    // panel needs no edits; changed panels can then keep an overlap attached.
    bool sameChildren(winrt::Windows::Foundation::Collections::IVector<xaml::UIElement> const &items,
                      std::vector<xaml::UIElement> const &held) {
        if (items.Size() != held.size()) return false;
        for (uint32_t index = 0; index < held.size(); ++index) {
            if (items.GetAt(index) != held[index]) return false;
        }
        return true;
    }

    // Detach an element from any previous XAML parent — both visual
    // (VisualTreeHelper::GetParent) and logical (FrameworkElement::Parent,
    // which persists on unloaded/off-tree Pages and ContentControls) — before
    // installing it as a navigated Page's Content; otherwise Page::Content
    // throws E_INVALIDARG (0x80070057) and leaves the navigated page blank.
    void detachFromOwner(xaml::DependencyObject const &owner, xaml::UIElement const &child) {
        if (!owner) return;
        if (auto ownerPanel = owner.try_as<controls::Panel>()) {
            uint32_t index;
            if (ownerPanel.Children().IndexOf(child, index)) ownerPanel.Children().RemoveAt(index);
            return;
        }
        if (auto border = owner.try_as<controls::Border>()) {
            if (border.Child() == child) border.Child(nullptr);
            return;
        }
        if (auto userControl = owner.try_as<controls::UserControl>()) {
            if (userControl.Content() == child) userControl.Content(nullptr);
            return;
        }
        if (auto contentControl = owner.try_as<controls::ContentControl>()) {
            if (contentControl.Content() == child) contentControl.Content(nullptr);
            return;
        }
        for (auto ancestor = owner; ancestor; ancestor = xaml::Media::VisualTreeHelper::GetParent(ancestor)) {
            if (auto userControl = ancestor.try_as<controls::UserControl>();
                userControl && userControl.Content() == child) {
                userControl.Content(nullptr);
                return;
            }
            if (auto contentControl = ancestor.try_as<controls::ContentControl>();
                contentControl && contentControl.Content() == child) {
                contentControl.Content(nullptr);
                return;
            }
        }
    }

    // Exact O(1) weak owner table for every UIElement placed into a Panel's
    // Children(). In WinUI 3, once a Panel leaves the visual tree (e.g. during
    // tab/sidebar/navigation swaps), BOTH VisualTreeHelper::GetParent and
    // FrameworkElement::Parent return nullptr even while oldPanel.Children()
    // still owns the element and throws 0x800f1000 on reuse/recycling.
    std::unordered_map<void *, winrt::weak_ref<controls::Panel>> &childPanelOwners() {
        static std::unordered_map<void *, winrt::weak_ref<controls::Panel>> owners;
        return owners;
    }

    void recordChildPanelOwner(controls::Panel const &owner, xaml::UIElement const &child) {
        if (!owner || !child) return;
        childPanelOwners()[winrt::get_abi(child)] = winrt::make_weak(owner);
    }

    void clearChildPanelOwner(xaml::UIElement const &child, controls::Panel const &expectedOwner = nullptr) {
        if (!child) return;
        auto &owners = childPanelOwners();
        auto found = owners.find(winrt::get_abi(child));
        if (found == owners.end()) return;
        if (!expectedOwner) {
            owners.erase(found);
            return;
        }
        auto existing = found->second.get();
        if (!existing || existing == expectedOwner) owners.erase(found);
    }

    bool detachFromTrackedPanel(xaml::UIElement const &child, controls::Panel const &exceptTarget = nullptr) {
        if (!child) return false;
        auto &owners = childPanelOwners();
        auto found = owners.find(winrt::get_abi(child));
        if (found == owners.end()) return false;
        auto oldPanel = found->second.get();
        if (!oldPanel) {
            owners.erase(found);
            return false;
        }
        if (exceptTarget && oldPanel == exceptTarget) return false;
        owners.erase(found);
        uint32_t index;
        if (oldPanel.Children().IndexOf(child, index)) {
            oldPanel.Children().RemoveAt(index);
            return true;
        }
        return false;
    }

    void detachFromAnyParent(xaml::UIElement const &child) {
        if (!child) return;
        detachFromTrackedPanel(child);
        if (auto fe = child.try_as<xaml::FrameworkElement>()) {
            if (auto logicalParent = fe.Parent()) {
                detachFromOwner(logicalParent, child);
            }
        }
        if (auto visualParent = xaml::Media::VisualTreeHelper::GetParent(child)) {
            detachFromOwner(visualParent, child);
        }
    }

    // A structural branch or recycled view can still belong to a previous XAML
    // owner — including an unloaded/off-tree Panel, Border, or ContentControl
    // where BOTH VisualTreeHelper::GetParent and FrameworkElement::Parent return
    // null. Check our weak panel-owner table first, then logical/visual parents.
    void detachFromForeignPanel(controls::Panel const &target, xaml::UIElement const &child) {
        if (!child) return;
        if (detachFromTrackedPanel(child, target)) return;
        if (auto fe = child.try_as<xaml::FrameworkElement>()) {
            if (auto logicalParent = fe.Parent(); logicalParent && logicalParent != target) {
                detachFromOwner(logicalParent, child);
            }
        }
        if (auto visualParent = xaml::Media::VisualTreeHelper::GetParent(child);
            visualParent && visualParent != target) {
            detachFromOwner(visualParent, child);
        }
    }

    std::optional<uint32_t> focusedChildIndex(controls::Panel const &owner) {
        auto root = owner.XamlRoot();
        if (!root) return std::nullopt;
        auto child = input::FocusManager::GetFocusedElement(root).try_as<xaml::DependencyObject>();
        while (child) {
            auto parent = xaml::Media::VisualTreeHelper::GetParent(child);
            if (parent == owner) {
                uint32_t index;
                if (owner.Children().IndexOf(child.as<xaml::UIElement>(), index)) return index;
                break;
            }
            child = parent;
        }
        return std::nullopt;
    }

    enum class EdgeSyncResult { Unchanged, Synced, Fallback };

    // A moving lazy window normally drops children at one edge and adds them at
    // the other. Keep the overlapping projected UIElements attached. Comparing
    // projections here is intentional: their ABI interface pointers need not
    // be identical even when they refer to the same XAML element.
    EdgeSyncResult syncEdgeChildren(controls::Panel const &owner,
                                    winrt::Windows::Foundation::Collections::IVector<xaml::UIElement> const &items,
                                    std::vector<xaml::UIElement> const &held) {
        auto oldCount = items.Size();
        auto newCount = static_cast<uint32_t>(held.size());
        uint32_t prefix = 0;
        while (prefix < oldCount && prefix < newCount && items.GetAt(prefix) == held[prefix]) ++prefix;
        if (prefix == oldCount && prefix == newCount) return EdgeSyncResult::Unchanged;
        if (prefix == std::min(oldCount, newCount)) {
            while (items.Size() > prefix) {
                clearChildPanelOwner(items.GetAt(items.Size() - 1), owner);
                items.RemoveAtEnd();
            }
            for (uint32_t index = prefix; index < newCount; ++index) {
                detachFromForeignPanel(owner, held[index]);
                items.Append(held[index]);
                recordChildPanelOwner(owner, held[index]);
            }
            return EdgeSyncResult::Synced;
        }

        uint32_t oldStart;
        if (items.IndexOf(held[prefix], oldStart) && oldStart > prefix
            && oldCount - oldStart <= newCount - prefix) {
            auto overlap = oldCount - oldStart;
            bool equal = true;
            for (uint32_t index = 0; index < overlap; ++index) {
                if (items.GetAt(oldStart + index) != held[prefix + index]) { equal = false; break; }
            }
            if (equal) {
                // A transition can move a retained input to the other edge.
                // Let the general reorder keep its native subtree attached.
                if (auto focused = focusedChildIndex(owner); focused && *focused >= prefix && *focused < oldStart)
                    return EdgeSyncResult::Fallback;
                for (uint32_t index = prefix; index < oldStart; ++index) {
                    clearChildPanelOwner(items.GetAt(prefix), owner);
                    items.RemoveAt(prefix);
                }
                for (uint32_t index = prefix + overlap; index < newCount; ++index) {
                    detachFromForeignPanel(owner, held[index]);
                    items.Append(held[index]);
                    recordChildPanelOwner(owner, held[index]);
                }
                return EdgeSyncResult::Synced;
            }
        }

        auto firstOld = items.GetAt(prefix);
        auto newStart = std::find(held.begin() + prefix, held.end(), firstOld);
        if (newStart != held.end()) {
            auto offset = static_cast<uint32_t>(newStart - (held.begin() + prefix));
            if (offset > 0 && newCount - prefix - offset <= oldCount - prefix) {
                auto overlap = newCount - prefix - offset;
                bool equal = true;
                for (uint32_t index = 0; index < overlap; ++index) {
                    if (items.GetAt(prefix + index) != held[prefix + offset + index]) { equal = false; break; }
                }
                if (equal) {
                    if (auto focused = focusedChildIndex(owner); focused && *focused >= prefix + overlap)
                        return EdgeSyncResult::Fallback;
                    while (items.Size() > prefix + overlap) {
                        clearChildPanelOwner(items.GetAt(items.Size() - 1), owner);
                        items.RemoveAtEnd();
                    }
                    for (uint32_t index = offset; index > 0; --index) {
                        detachFromForeignPanel(owner, held[prefix + index - 1]);
                        items.InsertAt(prefix, held[prefix + index - 1]);
                        recordChildPanelOwner(owner, held[prefix + index - 1]);
                    }
                    return EdgeSyncResult::Synced;
                }
            }
        }
        return EdgeSyncResult::Fallback;
    }

    void removeUnused(winrt::Windows::Foundation::Collections::IVector<xaml::UIElement> const &items,
                      std::vector<xaml::UIElement> const &held, controls::Panel const &owner = nullptr) {
        // Canonical COM identity avoids O(old * new) projected comparisons
        // when a lazy jump replaces an entire viewport. Both lists keep the
        // objects alive throughout this local membership check.
        std::unordered_set<::IUnknown *> retained;
        retained.reserve(held.size());
        for (auto const &child : held) retained.insert(child.as<::IUnknown>().get());
        for (uint32_t index = items.Size(); index > 0; --index) {
            auto current = items.GetAt(index - 1);
            if (!retained.contains(current.as<::IUnknown>().get())) {
                clearChildPanelOwner(current, owner);
                items.RemoveAt(index - 1);
            }
        }
    }

    void insertInOrder(winrt::Windows::Foundation::Collections::IVector<xaml::UIElement> const &items,
                       std::vector<xaml::UIElement> const &held, controls::Panel const &owner = nullptr) {
        if (sameChildren(items, held)) return;
        for (uint32_t index = 0; index < held.size(); ++index) {
            // A new tail need not search the prefix already put in order.
            if (index == items.Size()) {
                if (owner) detachFromForeignPanel(owner, held[index]);
                items.Append(held[index]);
                if (owner) recordChildPanelOwner(owner, held[index]);
                continue;
            }
            if (items.GetAt(index) == held[index]) continue;
            uint32_t previous;
            if (items.IndexOf(held[index], previous)) {
                // Reorder neighbors around a retained input. Removing its
                // ancestor from Children unloads the native focus scope.
                if (holdsFocus(held[index])) {
                    while (previous-- > index) {
                        clearChildPanelOwner(items.GetAt(index), owner);
                        items.RemoveAt(index);
                    }
                    continue;
                }
                items.RemoveAt(previous);
            }
            if (owner) detachFromForeignPanel(owner, held[index]);
            items.InsertAt(index, held[index]);
            if (owner) recordChildPanelOwner(owner, held[index]);
        }
    }

    struct MaskSourcePeer : peers::FrameworkElementAutomationPeerT<MaskSourcePeer> {
        using Base = peers::FrameworkElementAutomationPeerT<MaskSourcePeer>;
        MaskSourcePeer(xaml::FrameworkElement const &owner, bool hidden) : Base(owner), hidden(hidden) {}

        winrt::Windows::Foundation::Collections::IVector<peers::AutomationPeer> GetChildrenCore() {
            if (hidden) return winrt::single_threaded_vector<peers::AutomationPeer>();
            return Base::GetChildrenCore();
        }

        bool hidden;
    };

    /// A native redirection boundary, not another layout engine. Swift still
    /// measures and arranges the original children in the parent's coordinates.
    struct MaskSourcePanel : controls::PanelT<MaskSourcePanel> {
        explicit MaskSourcePanel(bool mask) : mask(mask) {
            Tag(winrt::box_value(L"maskSource"));
            HorizontalAlignment(xaml::HorizontalAlignment::Stretch);
            VerticalAlignment(xaml::VerticalAlignment::Stretch);
            if (mask) {
                IsHitTestVisible(false);
                gettingFocus = GettingFocus(winrt::auto_revoke,
                    guarded("handling a mask's GettingFocus",
                        [](xaml::UIElement const &, xaml::Input::GettingFocusEventArgs const &args) {
                            // A mask supplies drawing, never an input target. A
                            // routed focus request from any descendant ends here.
                            (void)args.TryCancel();
                        }));
            }
        }
        Size MeasureOverride(Size) { return Size(0, 0); }
        Size ArrangeOverride(Size final) { return final; }
        peers::AutomationPeer OnCreateAutomationPeer() {
            IInspectable self = *this;
            return winrt::make<MaskSourcePeer>(self.as<xaml::FrameworkElement>(), mask);
        }
        bool mask;
        xaml::UIElement::GettingFocus_revoker gettingFocus;
    };

    /// The same live visual-surface redirection as WinUI Gallery's OpacityMaskView.
    /// Keeping the hidden roots separate preserves every authored descendant's
    /// opacity, transform, clip, focus and native control identity.
    struct AlphaMask {
        controls::Panel content = winrt::make<MaskSourcePanel>(false).as<controls::Panel>();
        controls::Panel mask = winrt::make<MaskSourcePanel>(true).as<controls::Panel>();
        xaml::UIElement maskElement{nullptr};
        composition::CompositionVisualSurface contentSurface{nullptr}, maskSurface{nullptr};
        composition::CompositionSurfaceBrush sourceBrush{nullptr}, alphaBrush{nullptr};
        composition::CompositionMaskBrush brush{nullptr};
        composition::SpriteVisual output{nullptr};

        explicit AlphaMask(controls::Panel const &owner) {
            auto contentVisual = xaml::Hosting::ElementCompositionPreview::GetElementVisual(content);
            auto maskVisual = xaml::Hosting::ElementCompositionPreview::GetElementVisual(mask);
            auto compositor = contentVisual.Compositor();
            contentSurface = compositor.CreateVisualSurface();
            maskSurface = compositor.CreateVisualSurface();
            contentSurface.SourceVisual(contentVisual);
            maskSurface.SourceVisual(maskVisual);

            // VisualSurface omits its source root's own opacity. Hide only these
            // unstyled roots; the child's XAML/Composition opacity stays intact.
            contentVisual.Opacity(0);
            maskVisual.Opacity(0);
            sourceBrush = compositor.CreateSurfaceBrush(contentSurface);
            alphaBrush = compositor.CreateSurfaceBrush(maskSurface);
            for (auto const &surface : {sourceBrush, alphaBrush}) {
                surface.Stretch(composition::CompositionStretch::None);
                surface.HorizontalAlignmentRatio(0);
                surface.VerticalAlignmentRatio(0);
            }
            brush = compositor.CreateMaskBrush();
            brush.Source(sourceBrush);
            output = compositor.CreateSpriteVisual();
            output.Brush(brush);
            owner.Children().Append(content);
            owner.Children().Append(mask);
            xaml::Hosting::ElementCompositionPreview::SetElementChildVisual(owner, output);
        }

        void setChildren(std::vector<xaml::UIElement> const &held) {
            std::vector<xaml::UIElement> source, alpha;
            for (auto const &child : held) {
                (maskElement && child == maskElement ? alpha : source).push_back(child);
            }
            // Remove from both parents before a child's role changes; intersecting
            // children remain attached so updating a mask never remounts content.
            removeUnused(content.Children(), source, content);
            removeUnused(mask.Children(), alpha, mask);
            insertInOrder(content.Children(), source, content);
            insertInOrder(mask.Children(), alpha, mask);
            brush.Mask(maskElement ? alphaBrush : nullptr);
        }

        void measure(Size available) {
            content.Measure(available);
            mask.Measure(available);
        }

        void arrange(Size final) {
            // Use the same local coordinate window for source and mask. Resizing
            // changes the surfaces' window, not the shape's coordinate system.
            Rect room(0, 0, final.Width, final.Height);
            content.Arrange(room);
            mask.Arrange(room);
            winrt::Windows::Foundation::Numerics::float2 size{final.Width, final.Height};
            contentSurface.SourceSize(size);
            maskSurface.SourceSize(size);
            output.Size(size);
        }

        void close(controls::Panel const &owner) {
            xaml::Hosting::ElementCompositionPreview::SetElementChildVisual(owner, nullptr);
            output.Brush(nullptr);
            brush.Source(nullptr);
            brush.Mask(nullptr);
            contentSurface.SourceVisual(nullptr);
            maskSurface.SourceVisual(nullptr);
            sourceBrush.Surface(nullptr);
            alphaBrush.Surface(nullptr);
            maskElement = nullptr;
        }
    };

    /// What assistive technology reads of a panel: one it can press, as a tap, while its view listens for taps, and
    /// none of what stands in it while it is left out with its children.
    /// Design: docs/design/platforms/winui/input.md#pressed-by-assistive-technology
    struct SwiftOmniUIPanelPeer : peers::FrameworkElementAutomationPeerT<SwiftOmniUIPanelPeer, provider::IInvokeProvider> {
        using Base = peers::FrameworkElementAutomationPeerT<SwiftOmniUIPanelPeer, provider::IInvokeProvider>;

        SwiftOmniUIPanelPeer(xaml::FrameworkElement const &owner, int64_t view) : Base(owner), view(view) {}

        IInspectable GetPatternCore(peers::PatternInterface const &pattern) {
            if (pattern == peers::PatternInterface::Invoke && hearsTaps(view)) return *this;
            return Base::GetPatternCore(pattern);
        }

        void Invoke() {
            press(view);
        }

        winrt::Windows::Foundation::Collections::IVector<peers::AutomationPeer> GetChildrenCore();

        int64_t view;
    };

    struct SwiftOmniUIPanel : controls::PanelT<SwiftOmniUIPanel> {
        explicit SwiftOmniUIPanel(int64_t view) : view(view) {}
        ~SwiftOmniUIPanel();

        peers::AutomationPeer OnCreateAutomationPeer() {
            IInspectable self = *this;
            return winrt::make<SwiftOmniUIPanelPeer>(self.as<xaml::FrameworkElement>(), view);
        }

        Size MeasureOverride(Size available) {
            if (alphaMask) alphaMask->measure(available);
            double size[2] = {0, 0};
            double t0 = perfCounters.enabled ? perfNowMs() : 0.0;
            callbacks.measure(view, available.Width, available.Height, size);
            if (perfCounters.enabled) perfCounters.panelMeasureMs += perfNowMs() - t0;
            if (layoutTraceEnabled) traceLayoutEvent('M', view, available.Width, available.Height, size[0], size[1]);
            if (navigationViewport) navigationViewport.Measure({available.Width, available.Height + navigationTop + navigationBottom});
            return Size(static_cast<float>(size[0]), static_cast<float>(size[1]));
        }

        Size ArrangeOverride(Size final) {
            if (layoutTraceEnabled) traceLayoutEvent('A', view, final.Width, final.Height, 0, 0);
            EditorLayoutPass editors;
            if (alphaMask) alphaMask->arrange(final);
            inArrange = true;
            double t0 = perfCounters.enabled ? perfNowMs() : 0.0;
            callbacks.arrange(view, final.Width, final.Height);
            if (perfCounters.enabled) perfCounters.panelArrangeMs += perfNowMs() - t0;
            inArrange = false;
            if (displayLayer) {
                IInspectable self = *this;
                auto held = self.as<controls::Panel>();
                if (displayLayer->isEmpty() && !displayLayer->hasPersistentTileContainer()) {
                    // Hide empty non-tiled DisplayLayer synchronously without mutating owner.Children() during Arrange.
                    displayLayer->clear(held, true);
                    holdHitArea(held, view);
                } else {
                    displayLayer->arrange(held, final.Width, final.Height);
                }
            }
            {
                IInspectable self = *this;
                arrangePopoverProxies(self.as<controls::Panel>());
            }
            if (navigationViewport) {
                auto bounds = Rect(0, -navigationTop, final.Width, final.Height + navigationTop + navigationBottom);
                navigationViewport.Arrange(bounds);
            }
            return final;
        }

        int64_t view;
        void *registeredKey = nullptr;
        std::unique_ptr<AlphaMask> alphaMask;
        std::unique_ptr<DisplayLayer> displayLayer;
        bool inArrange = false;
        controls::Frame navigation{nullptr};
        // A stable ancestor clips both pages and XAML's unloading transition
        // visuals to this navigation column, independently of authored clips.
        controls::Grid navigationViewport{nullptr};
        float navigationTop = 0;
        float navigationBottom = 0;
        xaml::UIElement navigationContent{nullptr};
        // Unloaded Pages can still retain their Content after Frame navigates
        // away even when both VisualTreeHelper::GetParent and FrameworkElement::Parent
        // return null. Track live Pages weakly so re-hosting a retained element
        // always releases its previous Page cleanly before Page::Content(next).
        std::vector<winrt::weak_ref<controls::Page>> hostedPages;
        int64_t navigationPageID = 0;
        void (*navigationFinished)(int64_t, int64_t) = nullptr;

        void completeOutgoingDeparture(int64_t outgoingID) {
            auto finished = navigationFinished;
            auto number = view;
            if (!finished || outgoingID == 0 || !navigationViewport) return;
            // Reconciliation must run outside the native layout pass.
            navigationViewport.DispatcherQueue().TryEnqueue([finished, number, outgoingID] {
                finished(number, outgoingID);
            });
        }

        /// Whether assistive technology meets none of what stands in the panel.
        bool childrenHidden = false;
        xaml::FrameworkElement::EffectiveViewportChanged_revoker viewportChanged;
    };

    std::unordered_map<void *, SwiftOmniUIPanel *> &livePanels() {
        static std::unordered_map<void *, SwiftOmniUIPanel *> map;
        return map;
    }

    SwiftOmniUIPanel::~SwiftOmniUIPanel() {
        if (registeredKey) {
            livePanels().erase(registeredKey);
            registeredKey = nullptr;
        }
    }

    controls::Panel makeSwiftOmniUIPanel(int64_t view) {
        auto held = winrt::make<SwiftOmniUIPanel>(view).as<controls::Panel>();
        auto overrides = held.as<xaml::IFrameworkElementOverrides>();
        auto *owner = winrt::get_self<SwiftOmniUIPanel>(overrides);
        owner->registeredKey = winrt::get_abi(overrides);
        livePanels()[owner->registeredKey] = owner;
        return held;
    }

    SwiftOmniUIPanel *tryPanel(xaml::FrameworkElement const &element) {
        if (!element) return nullptr;
        auto overrides = element.try_as<xaml::IFrameworkElementOverrides>();
        if (!overrides) return nullptr;
        auto &map = livePanels();
        auto it = map.find(winrt::get_abi(overrides));
        return it == map.end() ? nullptr : it->second;
    }

    /// The panel a handle or a peer's owner holds, reached through an interface the panel implements itself: the
    /// panel it is made on answers the rest.
    SwiftOmniUIPanel *panel(xaml::UIElement const &element) {
        return winrt::get_self<SwiftOmniUIPanel>(element.as<xaml::IFrameworkElementOverrides>());
    }

    winrt::Windows::Foundation::Collections::IVector<peers::AutomationPeer> SwiftOmniUIPanelPeer::GetChildrenCore() {
        if (panel(Owner())->childrenHidden) return winrt::single_threaded_vector<peers::AutomationPeer>();
        return Base::GetChildrenCore();
    }
}

void swiftomniui::flushPanelDisplayLayer(xaml::FrameworkElement const &element) {
    try {
        auto *owner = tryPanel(element);
        if (!owner || !owner->displayLayer || owner->inArrange) return;
        if (auto held = element.try_as<controls::Panel>()) {
            owner->displayLayer->flushPendingPaint(held);
        }
    } catch (...) {}
}

bool swiftomniui::panelHasDisplayLayer(xaml::FrameworkElement const &element) {
    try {
        auto *owner = tryPanel(element);
        return owner && owner->displayLayer && !owner->displayLayer->isEmpty();
    } catch (...) {
        return false;
    }
}

bool swiftomniui::panelSampleDisplayLayerPixels(
    xaml::FrameworkElement const &element, double const *points, int32_t count, uint32_t *argb
) {
    try {
        auto *owner = tryPanel(element);
        if (!owner || !owner->displayLayer || owner->displayLayer->isEmpty()) return false;
        auto held = element.try_as<controls::Panel>();
        if (!held) return false;
        if (!owner->inArrange) {
            owner->displayLayer->flushPendingPaint(held);
        }
        return owner->displayLayer->samplePixels(held, points, count, argb);
    } catch (...) {
        return false;
    }
}

xaml::FrameworkElement swiftomniui::panelTileElementAt(
    xaml::FrameworkElement const &element, double x, double y, double &outOriginX, double &outOriginY
) {
    try {
        auto *owner = tryPanel(element);
        auto held = element.try_as<controls::Panel>();
        if (!owner || !held || !owner->displayLayer) return nullptr;
        if (!owner->inArrange) {
            owner->displayLayer->flushPendingPaint(held);
        }
        auto tileElem = owner->displayLayer->tileElement();
        if (!tileElem) return nullptr;
        // If a native sibling covers (x, y), let the panel itself render so the native child appears on top.
        auto children = held.Children();
        for (uint32_t i = 0; i < children.Size(); ++i) {
            auto child = children.GetAt(i);
            if (child == tileElem || child.Visibility() != xaml::Visibility::Visible) continue;
            if (auto fe = child.try_as<xaml::FrameworkElement>()) {
                if (auto shape = fe.try_as<xaml::Shapes::Shape>(); shape && !shape.Fill() && !shape.Stroke()) {
                    continue; // transparent anchorStandIn
                }
                auto off = child.ActualOffset();
                auto sz = child.ActualSize();
                if (x >= off.x && x < off.x + sz.x && y >= off.y && y < off.y + sz.y) {
                    return nullptr;
                }
            }
        }
        float ox = 0.0f, oy = 0.0f;
        auto border = owner->displayLayer->tileElementAt(static_cast<float>(x), static_cast<float>(y), ox, oy);
        if (!border) return nullptr;
        outOriginX = ox;
        outOriginY = oy;
        return border;
    } catch (...) {
        return nullptr;
    }
}

std::optional<std::pair<float, float>> swiftomniui::viewportMaterialTint(xaml::FrameworkElement const &viewport) {
    using xaml::Media::VisualTreeHelper;
    auto parent = VisualTreeHelper::GetParent(viewport);
    if (!parent) return std::nullopt;
    auto owner = VisualTreeHelper::GetParent(parent).try_as<xaml::FrameworkElement>();
    if (!owner || winrt::unbox_value_or<winrt::hstring>(owner.Tag(), L"") != L"acrylicViewport") return std::nullopt;
    auto host = winrt::get_self<HostedViewport>(owner.as<xaml::IFrameworkElementOverrides>());
    auto const &material = host->material;
    auto const &top = material.joinedEdge.tint ? material.joinedEdge : material.upper;
    if (host->control != viewport || !material.output || !top.tint || !material.lower.tint)
        return std::nullopt;
    return std::pair{top.tint.Opacity(), material.lower.tint.Opacity()};
}

bool swiftomniui::setViewportMaterial(xaml::FrameworkElement const &viewport, void const *key,
    std::vector<MaterialSection> rects) {
    auto parent = xaml::Media::VisualTreeHelper::GetParent(viewport);
    if (!parent) return false;
    auto owner = xaml::Media::VisualTreeHelper::GetParent(parent).try_as<xaml::FrameworkElement>();
    if (!owner || winrt::unbox_value_or<winrt::hstring>(owner.Tag(), L"") != L"acrylicViewport") return false;
    auto host = winrt::get_self<HostedViewport>(owner.as<xaml::IFrameworkElementOverrides>());
    if (host->control != viewport) return false;
    auto &requests = host->material.requests;
    const bool clearing = rects.empty();
    if (clearing) {
        if (requests.erase(key)) host->material.requestsChanged = true;
    } else {
        auto found = requests.find(key);
        if (found == requests.end() || found->second != rects) {
            requests.insert_or_assign(key, std::move(rects));
            host->material.requestsChanged = true;
        }
    }
    try {
        host->material.paint(viewport, host->sharp, host->surface);
        return host->material.output != nullptr;
    } catch (...) {
        report("setting the live scroll-edge material");
        requests.erase(key);
        host->material.clear(host->sharp, host->surface);
        return false;
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_panel_make(int64_t view) {
    try {
        return detach(makeSwiftOmniUIPanel(view));
    } catch (...) {
        report("making a panel");
        return nullptr;
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_navigation_make(int64_t view) {
    try {
        auto held = makeSwiftOmniUIPanel(view);
        auto owner = panel(held);
        owner->navigation = controls::Frame();
        owner->navigationViewport = controls::Grid();
        owner->navigationViewport.UseLayoutRounding(false);
        owner->navigationViewport.Children().Append(owner->navigation);
        owner->navigation.IsNavigationStackEnabled(false);
        owner->navigation.HorizontalContentAlignment(xaml::HorizontalAlignment::Stretch);
        owner->navigation.VerticalContentAlignment(xaml::VerticalAlignment::Stretch);
        xaml::Media::Animation::TransitionCollection transitions;
        transitions.Append(xaml::Media::Animation::NavigationThemeTransition());
        owner->navigation.ContentTransitions(transitions);
        owner->navigation.Navigated(guarded("hosting a navigated page",
            [navigation = winrt::make_weak(held)](IInspectable const &, xaml::Navigation::NavigationEventArgs const &args) {
                auto page = args.Content().as<controls::Page>();
                page.NavigationCacheMode(xaml::Navigation::NavigationCacheMode::Disabled);
                page.HorizontalContentAlignment(xaml::HorizontalAlignment::Stretch);
                page.VerticalContentAlignment(xaml::VerticalAlignment::Stretch);
                page.Background(nullptr);
                // Give the departing Page an unload transition as well.
                // Its inset bars stay in the same subtree as its body.
                xaml::Media::Animation::TransitionCollection pageTransitions;
                pageTransitions.Append(xaml::Media::Animation::NavigationThemeTransition());
                page.Transitions(pageTransitions);
                auto content = args.Parameter().as<xaml::UIElement>();
                if (auto ownerPanel = navigation.get()) {
                    auto *navOwner = panel(ownerPanel);
                    auto &pages = navOwner->hostedPages;
                    pages.erase(std::remove_if(pages.begin(), pages.end(), [&](auto const &weakPage) {
                        auto oldPage = weakPage.get();
                        if (!oldPage) return true;
                        if (oldPage != page && oldPage.Content() == content) {
                            oldPage.Content(nullptr);
                        }
                        return false;
                    }), pages.end());
                    pages.push_back(winrt::make_weak(page));
                }
                detachFromAnyParent(content);
                page.Content(content);
                page.Loaded([navigation](auto const &, auto const &) {
                    if (auto owner = navigation.get()) acrylicStructureChanged(owner);
                });
                page.Unloaded([navigation](auto const &, auto const &) {
                    if (auto owner = navigation.get()) acrylicStructureChanged(owner);
                });
            }));
        held.Children().Append(owner->navigationViewport);
        return detach(held);
    } catch (...) {
        report("making a navigation viewport");
        return nullptr;
    }
}

extern "C" int32_t swiftomniui_winui_navigation_set(
    SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef background, SwiftOmniUIObjectRef content,
    bool animated, bool back, int64_t pageID, void (*finished)(int64_t, int64_t)
) {
    try {
        auto held = as<controls::Panel>(handle);
        auto owner = panel(held);
        auto frame = owner->navigation;
        if (!frame) return 0;
        owner->navigationFinished = finished;
        std::vector<xaml::UIElement> children;
        if (background) children.push_back(as<xaml::UIElement>(background));
        children.push_back(owner->navigationViewport);
        removeUnused(held.Children(), children);
        insertInOrder(held.Children(), children);
        auto next = content ? as<xaml::UIElement>(content) : xaml::UIElement{nullptr};
        if (pageID == owner->navigationPageID && owner->navigationContent) {
            if (auto page = frame.Content().try_as<controls::Page>()) {
                // Drawing presenters may replace a page's native root without changing its identity.
                if (next != owner->navigationContent) {
                    page.Content(nullptr);
                    if (next) {
                        detachFromAnyParent(next);
                        page.Content(next);
                    }
                    owner->navigationContent = next;
                }
                return 0;
            }
        }
        auto outgoingPage = frame.Content().try_as<controls::Page>();
        auto outgoingID = owner->navigationPageID;
        if (!next) {
            frame.Content(nullptr);
            owner->navigationContent = nullptr;
            owner->navigationPageID = pageID;
            if (outgoingPage) outgoingPage.Content(nullptr);
            owner->completeOutgoingDeparture(outgoingID);
            acrylicStructureChanged(held);
            return 0;
        }
        // Release `next` from any previous Page before navigating so reviving a
        // page mid-transition never collides with its previous Page::Content.
        for (auto const &weakPage : owner->hostedPages) {
            if (auto oldPage = weakPage.get(); oldPage && oldPage.Content() == next) {
                oldPage.Content(nullptr);
            }
        }
        detachFromAnyParent(next);
        using namespace xaml::Media::Animation;
        NavigationTransitionInfo transition{nullptr};
        const bool useAnimation = animated && swiftomniui_winui_animations_enabled()
            && outgoingPage != nullptr && frame.IsLoaded();
        if (useAnimation) {
            SlideNavigationTransitionInfo slide;
            slide.Effect(back ? SlideNavigationTransitionEffect::FromLeft : SlideNavigationTransitionEffect::FromRight);
            transition = slide;
        } else {
            transition = SuppressNavigationTransitionInfo();
        }
        auto departureDone = std::make_shared<bool>(false);
        if (useAnimation && outgoingPage && outgoingID != 0) {
            auto weakHeld = winrt::make_weak(held);
            auto weakOutgoing = winrt::make_weak(outgoingPage);
            outgoingPage.Unloaded(guarded("finishing a navigation departure",
                [weakHeld, weakOutgoing, outgoingID, departureDone](IInspectable const &, xaml::RoutedEventArgs const &) {
                    if (*departureDone) return;
                    *departureDone = true;
                    auto held = weakHeld.get();
                    if (!held) return;
                    auto owner = panel(held);
                    if (auto page = weakOutgoing.get(); page && page.Content() != owner->navigationContent) {
                        page.Content(nullptr);
                    }
                    owner->completeOutgoingDeparture(outgoingID);
                    acrylicStructureChanged(held);
                }));
        }
        if (!frame.Navigate(winrt::xaml_typename<controls::Page>(), next, transition)) {
            *departureDone = true;
            return 0;
        }
        owner->navigationContent = next;
        owner->navigationPageID = pageID;
        if (!useAnimation && outgoingPage && outgoingID != 0) {
            *departureDone = true;
            if (outgoingPage.Content() != next) outgoingPage.Content(nullptr);
            owner->completeOutgoingDeparture(outgoingID);
        }
        acrylicStructureChanged(held);
        return useAnimation ? (back ? -1 : 1) : 0;
    } catch (...) {
        report("navigating the retained page");
        return 0;
    }
}

extern "C" void swiftomniui_winui_navigation_clear(SwiftOmniUIObjectRef handle) {
    try {
        auto owner = panel(as<xaml::UIElement>(handle));
        auto held = as<controls::Panel>(handle);
        owner->navigationFinished = nullptr;
        for (auto const &weakPage : owner->hostedPages) {
            if (auto oldPage = weakPage.get()) oldPage.Content(nullptr);
        }
        owner->hostedPages.clear();
        if (owner->navigation) owner->navigation.Content(nullptr);
        owner->navigationContent = nullptr;
        owner->navigationPageID = 0;
        owner->navigation = nullptr;
        owner->navigationViewport = nullptr;
        held.Children().Clear();
    } catch (...) { report("releasing a navigation viewport"); }
}

extern "C" void swiftomniui_winui_navigation_set_vertical_outsets(
    SwiftOmniUIObjectRef handle, double top, double bottom
) {
    try {
        auto owner = panel(as<xaml::UIElement>(handle));
        owner->navigationTop = static_cast<float>(std::max(0.0, top));
        owner->navigationBottom = static_cast<float>(std::max(0.0, bottom));
    } catch (...) { report("extending the navigation clip under native chrome"); }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_masked_panel_make(int64_t view) {
    try {
        auto held = makeSwiftOmniUIPanel(view);
        panel(held)->alphaMask = std::make_unique<AlphaMask>(held);
        return detach(held);
    } catch (...) {
        report("making an alpha-masked panel");
        return nullptr;
    }
}

extern "C" void swiftomniui_winui_masked_panel_set_children(
    SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef const *children, int32_t count, SwiftOmniUIObjectRef mask
) {
    try {
        auto owner = panel(as<xaml::UIElement>(handle));
        if (!owner->alphaMask) return;
        if (count < 0 || (count > 0 && !children)) throw winrt::hresult_invalid_argument();
        owner->alphaMask->maskElement = mask ? as<xaml::UIElement>(mask) : nullptr;
        std::vector<xaml::UIElement> held;
        held.reserve(count);
        for (int32_t index = 0; index < count; ++index) held.push_back(as<xaml::UIElement>(children[index]));
        owner->alphaMask->setChildren(held);
    } catch (...) {
        report("setting a panel's alpha source");
    }
}

extern "C" void swiftomniui_winui_masked_panel_clear(SwiftOmniUIObjectRef handle) {
    try {
        auto held = as<controls::Panel>(handle);
        auto owner = panel(held);
        if (owner->alphaMask) owner->alphaMask->close(held);
    } catch (...) {
        report("releasing a panel's alpha surfaces");
    }
}

extern "C" void swiftomniui_winui_detach_from_parent(SwiftOmniUIObjectRef handle) {
    try {
        if (!handle) return;
        detachFromAnyParent(as<xaml::UIElement>(handle));
    } catch (...) {
        report("detaching a recycled view from its parent");
    }
}

extern "C" void swiftomniui_winui_panel_set_children(
    SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef const *children, int32_t count
) {
    try {
        auto owner = borrow<controls::Panel>(handle);
        auto items = owner.Children();
        auto heldOwner = panel(owner);
        std::vector<xaml::UIElement> held;
        held.reserve(count + 1);
        if (heldOwner->displayLayer) {
            if (auto tile = heldOwner->displayLayer->tileElement()) {
                held.push_back(tile);
            }
        }
        for (int32_t index = 0; index < count; ++index) held.push_back(as<xaml::UIElement>(children[index]));
        // Preserve any transient popover anchor proxy attached to this host panel
        // while a Flyout anchored to a zero-COM flattened descendant is open.
        for (uint32_t i = 0; i < items.Size(); ++i) {
            auto existing = items.GetAt(i);
            if (auto fe = existing.try_as<xaml::FrameworkElement>()) {
                if (auto tag = fe.Tag().try_as<winrt::hstring>(); tag && *tag == L"SwiftOmniUIPopoverProxy") {
                    held.push_back(existing);
                }
            }
        }
        // A lazy window usually changes at its edges. Keep the intersecting
        // UIElements attached, preserving their native state and composition.
        // Only inserted elements can belong to another panel. Querying native
        // parents for the retained window repeats work for every dense row.
        auto sync = syncEdgeChildren(owner, items, held);
        if (sync == EdgeSyncResult::Unchanged) return;
        if (sync == EdgeSyncResult::Fallback) {
            removeUnused(items, held, owner);
            insertInOrder(items, held, owner);
        }
        acrylicStructureChanged(owner);
    } catch (...) {
        report("holding a panel's children");
    }
}

extern "C" void swiftomniui_winui_panel_hide_children(SwiftOmniUIObjectRef handle, bool hidden) {
    try {
        panel(as<xaml::UIElement>(handle))->childrenHidden = hidden;
    } catch (...) {
        report("hiding a panel's children from assistive technology");
    }
}

extern "C" void swiftomniui_winui_panel_prepare_display_host(SwiftOmniUIObjectRef handle) {
    try {
        auto element = as<xaml::FrameworkElement>(handle);
        auto owner = tryPanel(element);
        if (!owner || owner->inArrange) return;
        if (!owner->displayLayer) owner->displayLayer = std::make_unique<DisplayLayer>();
        owner->displayLayer->prepareVisualHost(element.as<controls::Panel>());
    } catch (...) {
        report("preparing a transition row's display host");
    }
}

extern "C" void swiftomniui_winui_panel_enable_viewport_tiles(SwiftOmniUIObjectRef handle) {
    try {
        auto held = as<controls::Panel>(handle);
        auto owner = panel(held);
        if (!owner->displayLayer) owner->displayLayer = std::make_unique<DisplayLayer>();
        owner->displayLayer->enableViewportTiling(held);
    } catch (...) {
        report("enabling viewport GPU tiles on a panel");
    }
}

static std::wstring utf8ToWstringPanel(char const *utf8) {
    if (!utf8 || !*utf8) return {};
    int len = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
    if (len <= 1) return {};
    std::wstring out(static_cast<size_t>(len - 1), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, utf8, -1, out.data(), len - 1);
    return out;
}

extern "C" void swiftomniui_winui_panel_set_display_list(
    SwiftOmniUIObjectRef handle,
    int32_t const *ints, int32_t intCount,
    double const *doubles, int32_t doubleCount,
    char const *const *strings, int32_t stringCount
) {
    try {
        auto held = as<controls::Panel>(handle);
        auto owner = panel(held);
        if (intCount <= 0) {
            if (owner->displayLayer) {
                if (owner->inArrange || owner->displayLayer->hasPersistentTileContainer()) {
                    owner->displayLayer->setCommands({}, held, owner->inArrange);
                } else {
                    owner->displayLayer->clear(held);
                    owner->displayLayer.reset();
                    holdHitArea(held, owner->view);
                }
            }
            return;
        }
        EncodedDisplayCommands cmds;
        cmds.ints.assign(ints, ints + intCount);
        if (doubleCount > 0 && doubles) cmds.doubles.assign(doubles, doubles + doubleCount);
        if (stringCount > 0 && strings) {
            cmds.strings.reserve(stringCount);
            for (int32_t i = 0; i < stringCount; ++i) {
                cmds.strings.push_back(utf8ToWstringPanel(strings[i]));
            }
        }
        if (!owner->displayLayer) owner->displayLayer = std::make_unique<DisplayLayer>();
        owner->displayLayer->setCommands(std::move(cmds), held, owner->inArrange);
    } catch (...) {
        report("setting a panel's GPU display list");
    }
}

extern "C" void swiftomniui_winui_panel_set_viewport_display_list(
    SwiftOmniUIObjectRef handle,
    double originX, double originY, double tileWidth, double tileHeight,
    double visibleX, double visibleY, double visibleWidth, double visibleHeight,
    int32_t const *ints, int32_t intCount,
    double const *doubles, int32_t doubleCount,
    char const *const *strings, int32_t stringCount
) {
    try {
        auto held = as<controls::Panel>(handle);
        auto owner = panel(held);
        if (intCount <= 0 || tileWidth <= 0 || tileHeight <= 0) {
            if (owner->displayLayer) {
                if (owner->inArrange || owner->displayLayer->hasPersistentTileContainer()) {
                    owner->displayLayer->setViewportCommands({}, 0.0f, 0.0f, 0.0f, 0.0f, held, owner->inArrange);
                } else {
                    owner->displayLayer->clear(held);
                    owner->displayLayer.reset();
                    holdHitArea(held, owner->view);
                }
            }
            return;
        }
        EncodedDisplayCommands cmds;
        cmds.ints.assign(ints, ints + intCount);
        if (doubleCount > 0 && doubles) cmds.doubles.assign(doubles, doubles + doubleCount);
        if (stringCount > 0 && strings) {
            cmds.strings.reserve(stringCount);
            for (int32_t i = 0; i < stringCount; ++i) {
                cmds.strings.push_back(utf8ToWstringPanel(strings[i]));
            }
        }
        if (!owner->displayLayer) owner->displayLayer = std::make_unique<DisplayLayer>();
        owner->displayLayer->setViewportCommands(
            std::move(cmds),
            static_cast<float>(originX), static_cast<float>(originY),
            static_cast<float>(tileWidth), static_cast<float>(tileHeight),
            held, owner->inArrange,
            {static_cast<float>(visibleX), static_cast<float>(visibleY),
             static_cast<float>(visibleWidth), static_cast<float>(visibleHeight)});
    } catch (...) {
        report("setting a panel's viewport GPU display list");
    }
}

extern "C" void swiftomniui_winui_panel_update_viewport_display_window(
    SwiftOmniUIObjectRef handle,
    double originX, double originY, double tileWidth, double tileHeight,
    double visibleX, double visibleY, double visibleWidth, double visibleHeight
) {
    try {
        auto held = as<controls::Panel>(handle);
        auto owner = panel(held);
        if (!owner->displayLayer) return;
        owner->displayLayer->updateViewportWindow(
            static_cast<float>(originX), static_cast<float>(originY),
            static_cast<float>(tileWidth), static_cast<float>(tileHeight),
            held, owner->inArrange,
            {static_cast<float>(visibleX), static_cast<float>(visibleY),
             static_cast<float>(visibleWidth), static_cast<float>(visibleHeight)});
    } catch (...) {
        report("updating a panel's viewport GPU display window");
    }
}

extern "C" void swiftomniui_winui_panel_clear_display_list(SwiftOmniUIObjectRef handle) {
    try {
        auto held = as<controls::Panel>(handle);
        auto owner = panel(held);
        if (owner->displayLayer) {
            if (owner->inArrange) {
                if (owner->displayLayer->hasPersistentTileContainer()) {
                    owner->displayLayer->setViewportCommands({}, 0.0f, 0.0f, 0.0f, 0.0f, held, true);
                } else {
                    owner->displayLayer->setCommands({}, held, true);
                }
            } else if (owner->displayLayer->hasPersistentTileContainer()) {
                owner->displayLayer->clear(held, false);
            } else {
                owner->displayLayer->clear(held, false);
                owner->displayLayer.reset();
                holdHitArea(held, owner->view);
            }
        }
    } catch (...) {
        report("clearing a panel's GPU display list");
    }
}

extern "C" void swiftomniui_winui_panel_set_display_visual_offset(
    SwiftOmniUIObjectRef handle, double x, double y
) {
    try {
        auto held = as<controls::Panel>(handle);
        auto owner = panel(held);
        if (!owner->displayLayer) owner->displayLayer = std::make_unique<DisplayLayer>();
        owner->displayLayer->setVisualOffset(static_cast<float>(x), static_cast<float>(y));
    } catch (...) {
        report("setting a panel's display visual offset");
    }
}

extern "C" void swiftomniui_winui_panel_set_display_visual_clip(
    SwiftOmniUIObjectRef handle, bool enabled, double left, double top, double right, double bottom
) {
    try {
        auto held = as<controls::Panel>(handle);
        auto owner = panel(held);
        if (!owner->displayLayer) owner->displayLayer = std::make_unique<DisplayLayer>();
        owner->displayLayer->setVisualClip(enabled, static_cast<float>(left), static_cast<float>(top),
                                           static_cast<float>(right), static_cast<float>(bottom));
    } catch (...) {
        report("setting a panel's display visual clip");
    }
}

extern "C" void swiftomniui_winui_panel_set_display_visual_opacity(
    SwiftOmniUIObjectRef handle, double opacity
) {
    try {
        auto held = as<controls::Panel>(handle);
        auto owner = panel(held);
        if (!owner->displayLayer) owner->displayLayer = std::make_unique<DisplayLayer>();
        owner->displayLayer->setVisualOpacity(static_cast<float>(opacity));
    } catch (...) {
        report("setting a panel's display visual opacity");
    }
}

extern "C" void swiftomniui_winui_panel_set_display_visual_transform2d(
    SwiftOmniUIObjectRef handle, double centerX, double centerY, double scaleX, double scaleY, double rotationDeg
) {
    try {
        auto held = as<controls::Panel>(handle);
        auto owner = panel(held);
        if (!owner->displayLayer) owner->displayLayer = std::make_unique<DisplayLayer>();
        owner->displayLayer->setVisualTransform2D(static_cast<float>(centerX), static_cast<float>(centerY),
                                                  static_cast<float>(scaleX), static_cast<float>(scaleY),
                                                  static_cast<float>(rotationDeg));
    } catch (...) {
        report("setting a panel's display visual 2D transform");
    }
}

extern "C" void swiftomniui_winui_panel_watch_viewport(SwiftOmniUIObjectRef handle, bool enabled) {
    try {
        auto element = as<xaml::FrameworkElement>(handle);
        auto owner = panel(element);
        owner->viewportChanged.revoke();
        if (enabled) {
            owner->viewportChanged = element.EffectiveViewportChanged(winrt::auto_revoke,
                guarded("handling EffectiveViewportChanged",
                    [view = owner->view](xaml::FrameworkElement const &, xaml::EffectiveViewportChangedEventArgs const &args) {
                        auto viewport = args.EffectiveViewport();
                        callbacks.viewportChanged(view, viewport.X, viewport.Y, viewport.Width, viewport.Height,
                            args.BringIntoViewDistanceX(), args.BringIntoViewDistanceY());
                    }));
        }
    } catch (...) {
        report("watching a panel's viewport");
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_hosted_viewport_make(SwiftOmniUIObjectRef control) {
    try { return detach(winrt::make<HostedViewport>(as<xaml::FrameworkElement>(control)).as<controls::Panel>()); }
    catch (...) { report("making a native scrolling control's allocation boundary"); return nullptr; }
}

extern "C" void swiftomniui_winui_hosted_viewport_set(
    SwiftOmniUIObjectRef handle, double top, double right, double bottom, double left
) {
    try {
        auto viewport = winrt::get_self<HostedViewport>(as<xaml::IFrameworkElementOverrides>(handle));
        const xaml::Thickness next{left, top, right, bottom};
        if (viewport->outsets == next) return;
        viewport->outsets = next;
        viewport->InvalidateArrange();
    } catch (...) { report("allocating a native scrolling control beneath safe chrome"); }
}
