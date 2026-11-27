// SPDX-License-Identifier: Apache-2.0

#include "Relay.h"
#include <memory>
#include <unordered_map>
#include <vector>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Storage.h>

using namespace swiftomniui;
namespace transfer = winrt::Windows::ApplicationModel::DataTransfer;

namespace {
    struct Destination {
        int64_t view;
        SwiftOmniUIFileDropCallback send;
        bool active = true;
        bool targeted = false;
        xaml::UIElement::DragEnter_revoker enter;
        xaml::UIElement::DragOver_revoker over;
        xaml::UIElement::DragLeave_revoker leave;
        xaml::UIElement::Drop_revoker drop;

        void target(bool value) {
            if (targeted == value) return;
            targeted = value;
            send(view, value ? 0 : 1, nullptr, 0, 0, 0);
        }
    };

    std::unordered_map<int64_t, std::shared_ptr<Destination>> destinations;

    bool offersFiles(xaml::DragEventArgs const &args) {
        return (args.AllowedOperations() & transfer::DataPackageOperation::Copy) != transfer::DataPackageOperation::None
            && args.DataView().Contains(transfer::StandardDataFormats::StorageItems());
    }

    winrt::fire_and_forget takeFiles(std::shared_ptr<Destination> target, xaml::DragEventArgs args,
                                   winrt::Windows::Foundation::Point point) {
        try {
            auto deferral = args.GetDeferral();
            try {
                std::vector<std::string> paths;
                auto items = co_await args.DataView().GetStorageItemsAsync();
                for (auto const &item : items) {
                    auto path = item.Path();
                    if (!path.empty()) paths.push_back(winrt::to_string(path));
                }
                if (target->active && !paths.empty()) {
                    std::vector<char const *> values;
                    values.reserve(paths.size());
                    for (auto const &path : paths) values.push_back(path.c_str());
                    target->targeted = false;
                    target->send(target->view, 2, values.data(), static_cast<int32_t>(values.size()), point.X, point.Y);
                } else {
                    args.AcceptedOperation(transfer::DataPackageOperation::None);
                    if (target->active) target->target(false);
                }
            } catch (...) {
                report("reading a file drop");
                args.AcceptedOperation(transfer::DataPackageOperation::None);
                if (target->active) target->target(false);
            }
            deferral.Complete();
        } catch (...) { report("completing a file drop"); }
    }
}

extern "C" void swiftomniui_winui_file_drop(
    SwiftOmniUIObjectRef handle, int64_t view, SwiftOmniUIFileDropCallback receive
) {
    try {
        auto old = destinations.find(view);
        if (!receive) {
            if (old == destinations.end()) return;
            auto target = old->second;
            target->active = false;
            target->enter.revoke();
            target->over.revoke();
            target->leave.revoke();
            target->drop.revoke();
            destinations.erase(old);
            as<xaml::UIElement>(handle).AllowDrop(false);
            return;
        }
        if (old != destinations.end()) return;
        auto element = as<xaml::UIElement>(handle);
        auto destination = std::make_shared<Destination>();
        destination->view = view;
        destination->send = receive;
        auto weak = std::weak_ptr<Destination>(destination);
        auto hover = [weak](IInspectable const &, xaml::DragEventArgs const &args) {
            auto target = weak.lock();
            if (!target || !target->active || args.Handled()) return;
            if (!offersFiles(args)) { target->target(false); return; }
            args.AcceptedOperation(transfer::DataPackageOperation::Copy);
            args.Handled(true);
            target->target(true);
        };
        destination->enter = element.DragEnter(winrt::auto_revoke, guarded("entering a file drop target", hover));
        destination->over = element.DragOver(winrt::auto_revoke, guarded("crossing a file drop target", hover));
        destination->leave = element.DragLeave(winrt::auto_revoke, guarded("leaving a file drop target",
            [weak](IInspectable const &, xaml::DragEventArgs const &) {
                if (auto target = weak.lock(); target && target->active) target->target(false);
            }));
        destination->drop = element.Drop(winrt::auto_revoke, guarded("starting a file drop",
            [weak](IInspectable const &sender, xaml::DragEventArgs const &args) {
                auto target = weak.lock();
                if (!target || !target->active || args.Handled() || !offersFiles(args)) return;
                auto point = args.GetPosition(sender.as<xaml::UIElement>());
                args.AcceptedOperation(transfer::DataPackageOperation::Copy);
                args.Handled(true);
                takeFiles(std::move(target), args, point);
            }));
        element.AllowDrop(true);
        destinations.emplace(view, std::move(destination));
    } catch (...) { report("configuring a file drop target"); }
}
