// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

#include "Relay.h"
#include "DirectScroll.h"

#include <array>
#include <memory>
#include <string>
#include <unordered_map>
#include <winrt/Microsoft.UI.Composition.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>

using namespace swiftomniui;

namespace {
    using Preview = xaml::Hosting::ElementCompositionPreview;
    using Element = xaml::FrameworkElement;

    void clearTranslation(Element const &element) {
        auto properties = Preview::GetElementVisual(element).Properties();
        properties.StopAnimation(L"Translation");
        properties.InsertVector3(L"Translation", {0, 0, 0});
    }

    struct Chrome {
        // The source, its header and ruler, and the bootstrap document surface.
        std::array<winrt::weak_ref<Element>, 4> members;

        void align() const {
            auto source = members[0].get();
            if (!source || !source.IsLoaded()) return;
            winrt::Microsoft::UI::Composition::CompositionPropertySet offsets{nullptr};
            if (isDirectScrollPanel(source)) {
                offsets = directScrollExpressionSource(source);
            } else if (auto scroller = source.try_as<controls::ScrollView>()) {
                if (auto presenter = scroller.ScrollPresenter()) {
                    offsets = presenter.ExpressionAnimationSources();
                }
            }
            if (!offsets) return;
            for (size_t index = 1; index < members.size(); ++index) {
                auto target = members[index].get();
                if (!target || !target.IsLoaded()) continue;
                Preview::SetIsTranslationEnabled(target, true);
                auto visual = Preview::GetElementVisual(target);
                // Use the very same compositor displacement as the document, including during inertia.
                // Both DirectScrollPanel (InteractionTracker) and ScrollPresenter expose Position and MinPosition.
                auto expr = index == 1
                    ? L"Vector3(scroll.MinPosition.X - scroll.Position.X, 0, 0)"
                    : index == 2
                        ? L"Vector3(scroll.Position.X - scroll.MinPosition.X, 0, 0)"
                        : L"Vector3(scroll.Position.X - scroll.MinPosition.X, scroll.Position.Y - scroll.MinPosition.Y, 0)";
                auto animation = visual.Compositor().CreateExpressionAnimation(expr);
                animation.SetReferenceParameter(L"scroll", offsets);
                visual.Properties().StartAnimation(L"Translation", animation);
            }
        }
    };

    struct Membership {
        std::shared_ptr<Chrome> chrome;
        int32_t role;
        winrt::event_token loaded;
    };
    // The element's Loaded handler owns its membership; the index never owns a view.
    std::unordered_map<std::string, std::weak_ptr<Chrome>> chromeByID;
    std::unordered_map<void *, std::weak_ptr<Membership>> membershipByElement;
}

extern "C" void swiftomniui_winui_scroll_chrome(SwiftOmniUIObjectRef handle, const char *id, int32_t role) {
    try {
        auto element = as<Element>(handle);
        auto key = winrt::get_abi(element);
        if (auto old = membershipByElement.find(key); old != membershipByElement.end()) {
            if (auto membership = old->second.lock()) {
                element.Loaded(membership->loaded);
                auto &member = membership->chrome->members[membership->role];
                if (member.get() == element) {
                    member = {};
                    if (membership->role != 0) {
                        clearTranslation(element);
                    } else {
                        for (size_t index = 1; index < membership->chrome->members.size(); ++index) {
                            if (auto target = membership->chrome->members[index].get()) clearTranslation(target);
                        }
                    }
                }
            }
            membershipByElement.erase(old);
        }
        if (!id) return;
        std::erase_if(chromeByID, [](auto const &entry) { return entry.second.expired(); });
        std::erase_if(membershipByElement, [](auto const &entry) { return entry.second.expired(); });
        auto &stored = chromeByID[id];
        auto chrome = stored.lock();
        if (!chrome) stored = chrome = std::make_shared<Chrome>();
        auto membership = std::make_shared<Membership>();
        membership->chrome = chrome;
        membership->role = role;
        chrome->members[role] = winrt::make_weak(element);
        membership->loaded = element.Loaded(guarded("aligning scroll chrome",
            [membership](auto const &, auto const &) { membership->chrome->align(); }));
        membershipByElement[key] = membership;
        chrome->align();
    } catch (...) {
        report("linking scroll chrome");
    }
}
