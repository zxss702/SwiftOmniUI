// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// The controls: a text block and a button, and what the user does to them.
// Each handler names its view by number and holds nothing of the control it is
// on.

#include "Automation.h"

#include <algorithm>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

#include <winrt/Windows.System.h>
#include <winrt/Windows.UI.h>
#include <winrt/Windows.UI.ViewManagement.h>
#include <winrt/Microsoft.UI.Xaml.Documents.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Markup.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>

using namespace swiftomniui;
namespace primitives = winrt::Microsoft::UI::Xaml::Controls::Primitives;

namespace {
    struct LabelData;
    using LabelTable = std::unordered_map<void *, std::weak_ptr<LabelData>>;
    struct LabelData {
        std::weak_ptr<LabelTable> table;
        void *handle = nullptr;
        int64_t view = 0;
        void (*ready)(int64_t) = nullptr;
        bool usesSpacing = false;
        bool hasRich = false;
        bool hasHighlighters = false;
        double baselineAdvance = 0;
        double singleLineHeight = 0;
        double spacingWidths[4] = {};
        double spacingHeights[4] = {};
        uint8_t spacingCount = 0;
        uint8_t spacingNext = 0;
        ~LabelData() {
            if (auto entries = table.lock()) {
                auto found = entries->find(handle);
                // A retained rich paragraph may outlive its old Border. Do
                // not erase a new label if XAML has reused that address.
                if (found != entries->end() && found->second.expired()) entries->erase(found);
            }
        }
    };

    std::shared_ptr<LabelTable> const &labelTable() {
        static auto table = std::make_shared<LabelTable>();
        return table;
    }
    std::shared_ptr<LabelData> labelData(SwiftOmniUIObjectRef handle) {
        auto const &table = labelTable();
        auto found = table->find(handle);
        return found == table->end() ? nullptr : found->second.lock();
    }
    std::shared_ptr<LabelData> followLabel(controls::Border const &label) {
        auto handle = static_cast<SwiftOmniUIObjectRef>(winrt::get_abi(label));
        if (auto data = labelData(handle)) return data;
        auto data = std::make_shared<LabelData>();
        auto table = labelTable();
        data->table = table;
        data->handle = handle;
        (*table)[handle] = data;
        // The native event owns the data, which owns no native object. Plain
        // labels need no ResourceDictionary or boxed callback cookies.
        label.Loaded(guarded("completing a loaded label's measurement",
            [data](IInspectable const &, xaml::RoutedEventArgs const &) {
                if (data->ready) data->ready(data->view);
            }));
        return data;
    }

    /// Whether a button keeps its pressed look - what `button_set_on` wrote
    /// into its tag, `isOn` worn on the element at all.
    bool keeps(primitives::ToggleButton const &button) {
        return winrt::unbox_value_or<bool>(button.Tag(), false);
    }

    /// Writes `value` under every look state a toggle's template names:
    /// `ToggleButton{property}{state}` - ordinary, pointed, pressed, and the
    /// checked and indeterminate ones a keeping button can sit in.
    enum class ToggleKeyGroup { Background, BorderBrush, Foreground };

    std::vector<IInspectable> const &toggleKeys(ToggleKeyGroup group) {
        auto build = [](wchar_t const *property) {
            std::vector<IInspectable> keys;
            keys.reserve(9);
            for (auto state : {L"", L"PointerOver", L"Pressed", L"Checked", L"CheckedPointerOver",
                               L"CheckedPressed", L"Indeterminate", L"IndeterminatePointerOver",
                               L"IndeterminatePressed"}) {
                keys.push_back(winrt::box_value((std::wstring(L"ToggleButton") + property + state).c_str()));
            }
            return keys;
        };
        static auto bg = build(L"Background");
        static auto border = build(L"BorderBrush");
        static auto fg = build(L"Foreground");
        return group == ToggleKeyGroup::Background ? bg
             : group == ToggleKeyGroup::BorderBrush ? border : fg;
    }

    IInspectable const &buttonStyleResourceKey() {
        static auto key = winrt::box_value(L"SwiftOmniUIButtonStyle");
        return key;
    }

    void keepToggleKeys(xaml::ResourceDictionary const &resources, ToggleKeyGroup group,
                        xaml::Media::Brush const &ordinary, xaml::Media::Brush const &pointed,
                        xaml::Media::Brush const &pressed, bool skipRemove = false) {
        auto const &keys = toggleKeys(group);
        xaml::Media::Brush const *values[9] = {
            &ordinary, &pointed, &pressed,
            &pressed, &pointed, &pressed,
            &ordinary, &pointed, &pressed,
        };
        for (size_t i = 0; i < 9; ++i) {
            auto const &name = keys[i];
            if (!skipRemove && resources.HasKey(name)) resources.Remove(name);
            if (*values[i]) resources.Insert(name, *values[i]);
        }
    }

    /// What a label with no background is drawn over: nothing, which is still hit across its bounds.
    xaml::Media::SolidColorBrush clearGround() {
        return solidBrush(0);
    }

    /// Dresses a control standing on the bar: no ground of its own - the bar shows through - and the bar's own
    /// faint fill under the pointer and pressed. A toggle reads the `ToggleButton*` keys, any other control the
    /// `Button*` ones.
    void barLook(controls::Control const &control) {
        auto resources = control.Resources();
        auto transparent = clearGround();
        auto theme = xaml::Application::Current().Resources();
        auto pointed = theme.Lookup(winrt::box_value(L"SubtleFillColorSecondaryBrush")).as<xaml::Media::Brush>();
        auto pressed = theme.Lookup(winrt::box_value(L"SubtleFillColorTertiaryBrush")).as<xaml::Media::Brush>();
        control.Background(transparent);
        control.BorderThickness({0, 0, 0, 0});
        control.CornerRadius({4, 4, 4, 4});
        keepToggleKeys(resources, ToggleKeyGroup::Background, transparent, pointed, pressed);
        keepToggleKeys(resources, ToggleKeyGroup::BorderBrush, transparent, transparent, transparent);
        struct State { wchar_t const *suffix; xaml::Media::Brush fill; };
        for (auto const &state : {State{L"", transparent}, State{L"PointerOver", pointed},
                                  State{L"Pressed", pressed}, State{L"Disabled", transparent}}) {
            resources.Insert(winrt::box_value(winrt::hstring(std::wstring(L"ButtonBackground") + state.suffix)), state.fill);
            resources.Insert(winrt::box_value(winrt::hstring(std::wstring(L"ButtonBorderBrush") + state.suffix)), transparent);
        }
    }
}

bool swiftomniui::wordsUseSpacing(SwiftOmniUIObjectRef handle) {
    auto data = labelData(handle);
    return data && data->usesSpacing;
}
void swiftomniui::wordsUseSpacing(SwiftOmniUIObjectRef handle, bool usesSpacing) {
    if (!usesSpacing) {
        if (auto data = labelData(handle)) {
            data->usesSpacing = false;
            data->baselineAdvance = 0;
            data->singleLineHeight = 0;
            data->spacingCount = 0;
            data->spacingNext = 0;
        }
        return;
    }
    followLabel(borrow<controls::Border>(handle))->usesSpacing = true;
}
void swiftomniui::wordsSetSpacingMetrics(SwiftOmniUIObjectRef handle, double baselineAdvance, double singleLineHeight) {
    if (baselineAdvance == singleLineHeight) {
        if (auto data = labelData(handle)) {
            data->usesSpacing = false;
            data->baselineAdvance = 0;
            data->singleLineHeight = 0;
            data->spacingCount = 0;
            data->spacingNext = 0;
        }
        return;
    }
    auto data = followLabel(borrow<controls::Border>(handle));
    data->usesSpacing = true;
    data->baselineAdvance = baselineAdvance;
    data->singleLineHeight = singleLineHeight;
    data->spacingCount = 0;
    data->spacingNext = 0;
}
bool swiftomniui::wordsSpacingMetrics(SwiftOmniUIObjectRef handle, double width, double &baselineAdvance,
                                      double &singleLineHeight, bool &hasDecision, double &decidedLineHeight) {
    auto data = labelData(handle);
    if (!data || !data->usesSpacing) return false;
    baselineAdvance = data->baselineAdvance;
    singleLineHeight = data->singleLineHeight;
    hasDecision = false;
    for (uint8_t i = 0; i < data->spacingCount; ++i) {
        if (data->spacingWidths[i] == width) {
            hasDecision = true;
            decidedLineHeight = data->spacingHeights[i];
            break;
        }
    }
    return true;
}
void swiftomniui::wordsRecordSpacingDecision(SwiftOmniUIObjectRef handle, double width, double lineHeight) {
    if (auto data = labelData(handle)) {
        for (uint8_t i = 0; i < data->spacingCount; ++i) {
            if (data->spacingWidths[i] == width) {
                data->spacingHeights[i] = lineHeight;
                return;
            }
        }
        uint8_t slot = data->spacingCount < 4 ? data->spacingCount++ : (data->spacingNext++ & 3);
        data->spacingWidths[slot] = width;
        data->spacingHeights[slot] = lineHeight;
    }
}
void swiftomniui::wordsClearSpacingDecision(SwiftOmniUIObjectRef handle) {
    if (auto data = labelData(handle)) {
        data->spacingCount = 0;
        data->spacingNext = 0;
    }
}
double swiftomniui::wordsSingleLineHeight(SwiftOmniUIObjectRef handle) {
    auto data = labelData(handle);
    return (data && data->usesSpacing) ? data->singleLineHeight : -1.0;
}
bool swiftomniui::wordsHasExtras(SwiftOmniUIObjectRef handle) {
    auto data = labelData(handle);
    return data && (data->hasRich || data->hasHighlighters);
}
void swiftomniui::wordsMarkExtras(SwiftOmniUIObjectRef handle, bool hasRich, bool hasHighlighters) {
    if (!hasRich && !hasHighlighters) {
        if (auto data = labelData(handle)) {
            data->hasRich = false;
            data->hasHighlighters = false;
        }
        return;
    }
    auto data = followLabel(borrow<controls::Border>(handle));
    data->hasRich = hasRich;
    data->hasHighlighters = hasHighlighters;
}
void swiftomniui::followRichWordsLoaded(SwiftOmniUIObjectRef handle, controls::RichTextBlock const &rich) {
    auto border = borrow<controls::Border>(handle);
    auto data = followLabel(border);
    rich.Loaded(guarded("completing an attached rich label's measurement",
        [data, weak = winrt::make_weak(border)](IInspectable const &sender, xaml::RoutedEventArgs const &) {
            if (auto border = weak.get())
                invalidateWordsMeasurement(static_cast<SwiftOmniUIObjectRef>(winrt::get_abi(border)));
            sender.as<xaml::UIElement>().InvalidateMeasure();
            if (data->ready) data->ready(data->view);
        }));
}

controls::TextBlock swiftomniui::wordsOf(IInspectable const &element) {
    if (auto block = element.try_as<controls::TextBlock>()) return block;
    if (auto border = element.try_as<controls::Border>()) {
        if (auto block = border.Child().try_as<controls::TextBlock>()) return block;
        return border.Tag().try_as<controls::TextBlock>();
    }
    return nullptr;
}

controls::TextBlock swiftomniui::labelWords(SwiftOmniUIObjectRef handle) {
    auto words = wordsOf(as<IInspectable>(handle));
    if (!words) winrt::throw_hresult(E_INVALIDARG);
    return words;
}

xaml::UIElement swiftomniui::metOf(IInspectable const &element) {
    if (auto border = element.try_as<controls::Border>()) {
        auto child = border.Child();
        if (child.try_as<controls::TextBlock>() || child.try_as<controls::RichTextBlock>()) return child;
    }
    return element.as<xaml::UIElement>();
}

controls::RichTextBlock swiftomniui::richWords(SwiftOmniUIObjectRef handle) {
    auto border = as<IInspectable>(handle).try_as<controls::Border>();
    return border ? border.Child().try_as<controls::RichTextBlock>() : nullptr;
}
void swiftomniui::syncRichWords(SwiftOmniUIObjectRef handle) {
    auto rich = richWords(handle); if (!rich) return;
    auto block = labelWords(handle);
    rich.FontFamily(block.FontFamily()); rich.FontSize(block.FontSize());
    rich.FontWeight(block.FontWeight()); rich.FontStyle(block.FontStyle()); rich.FontStretch(block.FontStretch());
    rich.Foreground(block.Foreground()); rich.CharacterSpacing(block.CharacterSpacing());
    rich.Language(block.Language()); rich.FlowDirection(block.FlowDirection());
    rich.TextReadingOrder(block.TextReadingOrder()); rich.IsTextScaleFactorEnabled(block.IsTextScaleFactorEnabled());
    rich.Padding(block.Padding()); rich.TextAlignment(block.TextAlignment());
    rich.TextWrapping(block.TextWrapping()); rich.TextTrimming(block.TextTrimming()); rich.MaxLines(block.MaxLines());
    rich.TextLineBounds(block.TextLineBounds()); rich.OpticalMarginAlignment(block.OpticalMarginAlignment());
    rich.LineHeight(block.LineHeight()); rich.LineStackingStrategy(block.LineStackingStrategy());
    rich.IsTextSelectionEnabled(block.IsTextSelectionEnabled()); rich.VerticalAlignment(block.VerticalAlignment());
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_text_make(void) {
    try {
        // The words stand in a border, which draws what they are drawn over and stands them across its height as
        // their alignment says: a text block does neither.
        controls::TextBlock block;
        // The outer label uses SOUI's DIP proposals. Its inner TextBlock
        // must use the same width and height when it measures and draws,
        // including small custom-font captions inside a fixed-height frame.
        block.UseLayoutRounding(false);
        block.TextWrapping(xaml::TextWrapping::Wrap);
        block.TextTrimming(xaml::TextTrimming::CharacterEllipsis);
        block.VerticalAlignment(xaml::VerticalAlignment::Top);
        controls::Border label;
        label.Background(clearGround());
        label.Child(block);
        return detach(label);
    } catch (...) {
        report("making a label");
        return nullptr;
    }
}

extern "C" void swiftomniui_winui_text_on_loaded(
    SwiftOmniUIObjectRef handle, int64_t view, void (*ready)(int64_t)
) {
    try {
        auto data = followLabel(borrow<controls::Border>(handle));
        data->view = view;
        data->ready = ready;
    } catch (...) { report("following a label's native attachment"); }
}

extern "C" void swiftomniui_winui_text_set_text(SwiftOmniUIObjectRef handle, char const *utf8) {
    try {
        invalidateWordsMeasurement(handle);
        auto block = labelWords(handle);
        if (wordsHasExtras(handle)) {
            if (richWords(handle)) {
                auto border = borrow<controls::Border>(handle); border.Child(block); border.Tag(nullptr);
            }
            auto highlighters = block.TextHighlighters();
            if (highlighters.Size() > 0) highlighters.Clear();
            wordsMarkExtras(handle, false, false);
        }
        block.Text(text(utf8));
    } catch (...) {
        report("setting a label's words");
    }
}

extern "C" void swiftomniui_winui_text_after_layout(
    SwiftOmniUIObjectRef handle, int64_t view, void (*ready)(int64_t)
) {
    try {
        auto label = borrow<controls::Border>(handle);
        auto token = std::make_shared<winrt::event_token>();
        *token = label.LayoutUpdated(guarded("publishing arranged text geometry",
            [weak = winrt::make_weak(label), token, view, ready](auto const &, auto const &) {
                if (auto label = weak.get()) {
                    auto block = label.Child().try_as<xaml::FrameworkElement>();
                    if (!block || !block.IsLoaded() || block.ActualWidth() <= 0 || block.ActualHeight() <= 0) return;
                    label.LayoutUpdated(*token);
                    if (ready) ready(view);
                }
            }));
    } catch (...) { report("waiting for native text layout"); }
}

extern "C" void swiftomniui_winui_text_set_background(SwiftOmniUIObjectRef handle, SwiftOmniUIBrush background) {
    try {
        auto fill = brush(background);
        borrow<controls::Border>(handle).Background(fill ? fill : clearGround());
    } catch (...) {
        report("setting what a label is drawn over");
    }
}

extern "C" void swiftomniui_winui_text_set_vertical(SwiftOmniUIObjectRef handle, int32_t vertical) {
    try {
        labelWords(handle).VerticalAlignment(vertical == 1 ? xaml::VerticalAlignment::Center
                                             : vertical == 2 ? xaml::VerticalAlignment::Bottom
                                                             : xaml::VerticalAlignment::Stretch);
        syncRichWords(handle);
    } catch (...) {
        report("standing a label's words across its height");
    }
}

namespace {
    /// What every button of ours reports: its checks - taken back at once on one that keeps nothing - its click,
    /// and being held down and let go.
    void wireButton(primitives::ToggleButton const &button, int64_t view) {
        button.Checked(guarded("handling Checked", [view](IInspectable const &sender, xaml::RoutedEventArgs const &) {
            auto b = sender.as<primitives::ToggleButton>();
            if (!keeps(b)) { b.IsChecked(false); return; }
            callbacks.toggled(view, true);
        }));
        button.Unchecked(guarded("handling Unchecked", [view](IInspectable const &sender, xaml::RoutedEventArgs const &) {
            if (keeps(sender.as<primitives::ToggleButton>())) callbacks.toggled(view, false);
        }));
        button.Click(guarded("handling Click",
            [view](IInspectable const &, xaml::RoutedEventArgs const &) { callbacks.clicked(view); }));
        // Held down by a pointer or a key, and let go: what WinUI's own pressed look follows.
        button.RegisterPropertyChangedCallback(
            controls::Primitives::ButtonBase::IsPressedProperty(),
            [view](xaml::DependencyObject const &sender, xaml::DependencyProperty const &) {
                callbacks.held(view, sender.as<controls::Primitives::ButtonBase>().IsPressed());
            });
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_button_make(int64_t view) {
    try {
        // A staying-pressed button at heart: it draws the platform's ordinary
        // button until `isOn` gives it a state to keep - a press on one that
        // keeps nothing has its check taken back at once, to false rather than
        // nothing: nothing is the button's THIRD, indeterminate look, which
        // keeps none of the resources the look set.
        primitives::ToggleButton button;
        wireButton(button, view);
        return detach(button);
    } catch (...) {
        report("making a button");
        return nullptr;
    }
}

extern "C" void swiftomniui_winui_button_on_loaded(
    SwiftOmniUIObjectRef handle, int64_t view, void (*ready)(int64_t)
) {
    try {
        as<primitives::ToggleButton>(handle).Loaded(guarded("refreshing button measurement after attachment",
            [view, ready](IInspectable const &, xaml::RoutedEventArgs const &) {
                if (ready) ready(view);
            }));
    } catch (...) { report("following a button's native attachment"); }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_toolbar_button_make(int64_t view) {
    try {
        // The bar's own button, WinUI's AppBarToggleButton: momentary until `button_set_on` has it keep a state -
        // a press on one that keeps nothing is taken back at once. Its icon slot and label are what it shows;
        // `toolbar_button_set_icon` and `set_caption` fill them.
        controls::AppBarToggleButton button;
        button.LabelPosition(controls::CommandBarLabelPosition::Collapsed);
        wireButton(button, view);
        return detach(button);
    } catch (...) {
        report("making a toolbar button");
        return nullptr;
    }
}

extern "C" void swiftomniui_winui_button_set_on(SwiftOmniUIObjectRef handle, int32_t toggleable, int32_t on) {
    try {
        // Asked for, not borrowed: the bar's button is an AppBarToggleButton, whose default interface is not
        // ToggleButton's - IsChecked read through it calls another method of its table.
        auto button = as<primitives::ToggleButton>(handle);
        // The mark of a staying-pressed button, read by the checks above.
        button.Tag(winrt::box_value(toggleable != 0));
        auto want = toggleable != 0 && on != 0;
        auto current = button.IsChecked();
        if ((current && current.Value()) != want)
            button.IsChecked(winrt::Windows::Foundation::IReference<bool>(want));
    } catch (...) {
        report("turning a button on or off");
    }
}

extern "C" void swiftomniui_winui_button_set_look(
    SwiftOmniUIObjectRef handle, SwiftOmniUIBrush background, SwiftOmniUIBrush stroke, double strokeWidth,
    double underPointer, double pressed
) {
    try {
        auto button = as<primitives::ToggleButton>(handle);
        auto resources = button.Resources();
        auto const &styleKey = buttonStyleResourceKey();
        auto style = resources.HasKey(styleKey) ? winrt::unbox_value<int>(resources.Lookup(styleKey)) : 0;
        auto captionOnly = style == 3 || style == 4;
        auto hasStyledFill = style == 2 || captionOnly;
        // Under the pointer and pressed, the fill is drawn a little fainter each time, as WinUI's own buttons draw it.
        auto fill = brush(background);
        auto faded = [&](double opacity) -> xaml::Media::Brush {
            if (background.kind == 1) {
                uint32_t argb = background.count > 0 ? background.colors[0] : 0;
                uint32_t a = static_cast<uint32_t>(std::clamp(((argb >> 24) & 0xFF) * opacity + 0.5, 0.0, 255.0));
                return solidBrush((a << 24) | (argb & 0x00FFFFFFu));
            }
            auto made = brush(background);
            if (made) made.Opacity(opacity);
            return made;
        };
        if (fill || !hasStyledFill) {
            if (!captionOnly) {
                keepToggleKeys(resources, ToggleKeyGroup::Background, fill, faded(underPointer), faded(pressed));
            }
            if (fill) button.Background(fill);
            else button.ClearValue(controls::Control::BackgroundProperty());
        }

        auto outline = strokeWidth > 0 ? brush(stroke) : xaml::Media::Brush{nullptr};
        if (outline || !captionOnly) {
            if (!captionOnly) {
                keepToggleKeys(resources, ToggleKeyGroup::BorderBrush, outline, outline, outline);
            }
            if (outline) {
                button.BorderBrush(outline);
                button.BorderThickness({strokeWidth, strokeWidth, strokeWidth, strokeWidth});
            } else {
                button.ClearValue(controls::Control::BorderBrushProperty());
                button.ClearValue(controls::Control::BorderThicknessProperty());
            }
        }
    } catch (...) {
        report("dressing a button");
    }
}

extern "C" void swiftomniui_winui_button_set_corner_radius(SwiftOmniUIObjectRef handle, double radius) {
    try {
        auto button = as<primitives::ToggleButton>(handle);
        if (radius >= 0) button.CornerRadius({radius, radius, radius, radius});
        else button.ClearValue(controls::Control::CornerRadiusProperty());
    } catch (...) { report("setting a button's corners"); }
}

namespace {
    using Automation = xaml::Automation::AutomationProperties;
    controls::StackPanel pictureFace(controls::ContentControl const &button) {
        auto panel = button.Content().try_as<controls::StackPanel>();
        return panel && panel.Tag().try_as<controls::TextBlock>() ? panel : nullptr;
    }
    void disownPictureCaption(controls::ContentControl const &button, controls::StackPanel const &panel) {
        if (panel && Automation::GetLabeledBy(button) == panel.Tag().as<controls::TextBlock>())
            button.ClearValue(Automation::LabeledByProperty());
    }
    xaml::FrameworkElement pictureIn(controls::StackPanel const &panel) {
        if (panel) {
            for (auto const &child : panel.Children()) {
                if (child.try_as<controls::Image>() || child.try_as<controls::FontIcon>())
                    return child.as<xaml::FrameworkElement>();
            }
        }
        return nullptr;
    }
}

controls::TextBlock swiftomniui::buttonPictureCaption(controls::ContentControl const &button) {
    if (auto panel = pictureFace(button)) return panel.Tag().as<controls::TextBlock>();
    return nullptr;
}

std::string swiftomniui::buttonPictureFact(controls::Primitives::ToggleButton const &button, std::string_view what) {
    auto panel = pictureFace(button);
    auto picture = pictureIn(panel);
    if (!picture || !picture.IsLoaded()) return "";
    auto caption = panel.Tag().as<controls::TextBlock>();
    if (what == "buttonIcon") {
        if (auto image = picture.try_as<controls::Image>()) {
            auto pixels = image.Source().try_as<xaml::Media::Imaging::BitmapSource>();
            if (pixels && pixels.PixelWidth() > 0 && pixels.PixelHeight() > 0) {
                // Confirm the resolved asset is the decoded source actually installed, not just a Tag.
                auto file = winrt::unbox_value_or<winrt::hstring>(image.Tag(), L"");
                if (!file.empty() && pictureSource(file.c_str()) == image.Source()) return winrt::to_string(file);
            }
        }
        return "";
    }
    if (what == "buttonIconImageSize") {
        if (auto image = picture.try_as<controls::Image>()) {
            auto pixels = image.Source().try_as<xaml::Media::Imaging::BitmapSource>();
            if (pixels) return std::to_string(pixels.PixelWidth()) + "," + std::to_string(pixels.PixelHeight());
        }
        return "";
    }
    if (what == "buttonIconGlyph") {
        if (auto glyph = picture.try_as<controls::FontIcon>()) return winrt::to_string(glyph.Glyph());
        return "";
    }
    bool windowSpace = what == "buttonIconWindowFrame" || what == "buttonIconCaptionWindowFrame";
    if (windowSpace || what == "buttonIconFrame" || what == "buttonIconCaptionFrame") {
        bool pictureFrame = what == "buttonIconFrame" || what == "buttonIconWindowFrame";
        xaml::FrameworkElement child = pictureFrame ? picture : caption.as<xaml::FrameworkElement>();
        if (!child.IsLoaded() || child.Visibility() != xaml::Visibility::Visible) return "";
        xaml::UIElement target = windowSpace ? nullptr : button.as<xaml::UIElement>();
        auto bounds = child.TransformToVisual(target).TransformBounds(
            {0, 0, static_cast<float>(child.ActualWidth()), static_cast<float>(child.ActualHeight())});
        return std::to_string(bounds.X) + "," + std::to_string(bounds.Y) + "," +
               std::to_string(bounds.Width) + "," + std::to_string(bounds.Height);
    }
    if (what == "buttonIconSpacing") return std::to_string(panel.Spacing());
    if (what == "buttonIconPosition") {
        auto first = panel.Children().GetAt(0) == picture;
        if (panel.Orientation() == controls::Orientation::Horizontal) return first ? "0" : "2";
        return first ? "1" : "3";
    }
    return "";
}

extern "C" void swiftomniui_winui_button_set_picture(
    SwiftOmniUIObjectRef handle, char const *captionText, char const *symbol, char const *files,
    double width, double height, int32_t placement, double spacing, int32_t aspect) {
    try {
        auto button = as<primitives::ToggleButton>(handle);
        auto panel = pictureFace(button);
        auto words = text(captionText);
        auto file = pictureFile(files);
        auto old = pictureIn(panel);
        xaml::FrameworkElement picture{nullptr};
        double intrinsicWidth = 16, intrinsicHeight = 16;
        if (!file.empty()) {
            auto image = old.try_as<controls::Image>();
            if (!image) image = controls::Image();
            if (!image.Source() || winrt::unbox_value_or<winrt::hstring>(image.Tag(), L"") != file) {
                xaml::Media::ImageSource decoded{nullptr};
                try { decoded = pictureSource(file); }
                catch (...) { report("decoding a button picture"); }
                image.Source(decoded);
                image.Tag(decoded ? winrt::box_value(winrt::hstring(file)) : nullptr);
            }
            if (auto bitmap = image.Source().try_as<xaml::Media::Imaging::BitmapSource>()) {
                intrinsicWidth = bitmap.PixelWidth();
                intrinsicHeight = bitmap.PixelHeight();
                image.Stretch(aspect == 1 ? xaml::Media::Stretch::UniformToFill :
                              aspect == 2 ? xaml::Media::Stretch::Fill :
                              aspect == 3 ? xaml::Media::Stretch::None : xaml::Media::Stretch::Uniform);
                picture = image;
            }
        } else if (symbol && *symbol) {
            auto glyph = old.try_as<controls::FontIcon>();
            if (!glyph) {
                glyph = controls::FontIcon();
                glyph.FontFamily(xaml::Media::FontFamily(L"Segoe Fluent Icons"));
            }
            glyph.Glyph(text(symbol));
            picture = glyph;
        }

        if (!picture) {
            disownPictureCaption(button, panel);
            auto current = winrt::unbox_value_or<winrt::hstring>(button.Content(), L"");
            if (panel || button.Content().try_as<xaml::UIElement>() || current != words)
                button.Content(winrt::box_value(words));
            return;
        }
        bool authoredWidth = std::isfinite(width) && width >= 0;
        bool authoredHeight = std::isfinite(height) && height >= 0;
        if (!authoredWidth)
            width = authoredHeight && intrinsicHeight > 0 ? height * intrinsicWidth / intrinsicHeight : intrinsicWidth;
        if (!authoredHeight)
            height = authoredWidth && intrinsicWidth > 0 ? width * intrinsicHeight / intrinsicWidth : intrinsicHeight;
        picture.Width(width);
        picture.Height(height);
        if (auto glyph = picture.try_as<controls::FontIcon>()) glyph.FontSize(std::max(0.1, std::min(width, height)));
        picture.HorizontalAlignment(xaml::HorizontalAlignment::Center);
        picture.VerticalAlignment(xaml::VerticalAlignment::Center);
        picture.IsHitTestVisible(false);

        if (!panel) {
            panel = controls::StackPanel();
            panel.HorizontalAlignment(xaml::HorizontalAlignment::Center);
            panel.VerticalAlignment(xaml::VerticalAlignment::Center);
            controls::TextBlock caption;
            caption.VerticalAlignment(xaml::VerticalAlignment::Center);
            caption.HorizontalAlignment(xaml::HorizontalAlignment::Center);
            panel.Tag(caption);
        }
        auto caption = panel.Tag().as<controls::TextBlock>();
        caption.Text(words);
        caption.Visibility(words.empty() ? xaml::Visibility::Collapsed : xaml::Visibility::Visible);
        panel.Orientation(placement == 1 || placement == 3 ? controls::Orientation::Vertical : controls::Orientation::Horizontal);
        panel.Spacing(words.empty() ? 0 : spacing);
        auto children = panel.Children();
        bool first = placement == 0 || placement == 1;
        xaml::UIElement before = first ? picture.as<xaml::UIElement>() : caption.as<xaml::UIElement>();
        xaml::UIElement after = first ? caption.as<xaml::UIElement>() : picture.as<xaml::UIElement>();
        if (children.Size() != 2 || children.GetAt(0) != before || children.GetAt(1) != after) {
            children.Clear();
            children.Append(before);
            children.Append(after);
        }
        if (button.Content() != panel) button.Content(panel);
        if (words.empty()) disownPictureCaption(button, panel);
        else if (!Automation::GetLabeledBy(button)) Automation::SetLabeledBy(button, caption);
    } catch (...) { report("giving a button its picture face"); }
}

extern "C" void swiftomniui_winui_button_set_face(SwiftOmniUIObjectRef handle, SwiftOmniUIObjectRef content) {
    try {
        auto control = as<controls::ContentControl>(handle);
        auto next = content ? as<xaml::UIElement>(content) : xaml::UIElement{nullptr};
        if (control.Content() != next) {
            disownPictureCaption(control, pictureFace(control));
            control.Content(next);
        }
        control.HorizontalContentAlignment(xaml::HorizontalAlignment::Stretch);
        control.VerticalContentAlignment(xaml::VerticalAlignment::Stretch);
    } catch (...) { report("giving a button its label view"); }
}

extern "C" void swiftomniui_winui_set_caption(SwiftOmniUIObjectRef handle, char const *utf8) {
    try {
        auto control = as<controls::ContentControl>(handle);
        auto words = text(utf8);
        if (setBarButtonCaption(control, words)) return;
        if (auto panel = pictureFace(control)) {
            auto caption = panel.Tag().as<controls::TextBlock>();
            caption.Text(words);
            caption.Visibility(words.empty() ? xaml::Visibility::Collapsed : xaml::Visibility::Visible);
        } else control.Content(winrt::box_value(words));
    } catch (...) {
        report("setting a caption");
    }
}

extern "C" void swiftomniui_winui_toolbar_button_set_look(SwiftOmniUIObjectRef handle) {
    // The app menu's trigger on the bar.
    try {
        barLook(as<controls::Control>(handle));
    } catch (...) { report("styling a toolbar button"); }
}

namespace {
    /// Process-wide minimal ControlTemplate for `.plain` and `.borderless` buttons:
    /// avoids WinUI's heavy default ToggleButton template (VisualStateManager,
    /// Storyboards, and 24 per-instance ResourceDictionary inserts) while keeping
    /// full native ToggleButton focus, click, keyboard, and Narrator UIA support.
    xaml::Style const &minimalToggleStyle(bool plain) {
        auto make = [](wchar_t const *paddingSetter) {
            std::wstring markup =
                LR"(<Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="ToggleButton">)"
                LR"(<Setter Property="Background" Value="#00000000" />)"
                LR"(<Setter Property="BorderBrush" Value="#00000000" />)"
                LR"(<Setter Property="BorderThickness" Value="0" />)"
                LR"(<Setter Property="Foreground" Value="{ThemeResource TextFillColorPrimaryBrush}" />)"
                LR"(<Setter Property="HorizontalContentAlignment" Value="Center" />)"
                LR"(<Setter Property="VerticalContentAlignment" Value="Center" />)";
            markup += paddingSetter;
            markup +=
                LR"(<Setter Property="Template"><Setter.Value>)"
                LR"(<ControlTemplate TargetType="ToggleButton">)"
                LR"(<Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="{TemplateBinding CornerRadius}" Padding="{TemplateBinding Padding}">)"
                LR"(<ContentPresenter Name="ContentPresenter" Content="{TemplateBinding Content}" ContentTemplate="{TemplateBinding ContentTemplate}" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}" />)"
                LR"(</Border></ControlTemplate></Setter.Value></Setter></Style>)";
            return new std::optional<xaml::Style>(xaml::Markup::XamlReader::Load(markup).as<xaml::Style>());
        };
        static auto const *plainStyle = make(
            LR"(<Setter Property="Padding" Value="0" /><Setter Property="MinWidth" Value="0" /><Setter Property="MinHeight" Value="0" />)");
        static auto const *borderlessStyle = make(
            LR"(<Setter Property="Padding" Value="11,5,11,6" />)");
        return plain ? **plainStyle : **borderlessStyle;
    }
}

extern "C" void swiftomniui_winui_button_set_style(SwiftOmniUIObjectRef handle, int kind) {
    try {
        auto button = as<primitives::ToggleButton>(handle);
        auto resources = button.Resources();
        auto const &styleKey = buttonStyleResourceKey();
        auto previous = resources.HasKey(styleKey) ? winrt::unbox_value<int>(resources.Lookup(styleKey)) : 0;
        if (previous == kind) return;
        bool const fresh = previous == 0;
        if (previous == 2) {
            xaml::Media::Brush nothing{nullptr};
            button.ClearValue(controls::Control::ForegroundProperty());
            keepToggleKeys(resources, ToggleKeyGroup::Foreground, nothing, nothing, nothing);
            keepToggleKeys(resources, ToggleKeyGroup::Background, nothing, nothing, nothing);
            keepToggleKeys(resources, ToggleKeyGroup::BorderBrush, nothing, nothing, nothing);
            button.ClearValue(controls::Control::BackgroundProperty());
            button.ClearValue(controls::Control::BorderBrushProperty());
            button.ClearValue(controls::Control::BorderThicknessProperty());
            button.ClearValue(controls::Control::PaddingProperty());
            button.ClearValue(xaml::FrameworkElement::MinWidthProperty());
            button.ClearValue(xaml::FrameworkElement::MinHeightProperty());
        } else if (previous == 3 || previous == 4) {
            button.ClearValue(xaml::FrameworkElement::StyleProperty());
        }
        resources.Insert(styleKey, winrt::box_value(kind));
        if (kind == 2) {
            static winrt::Windows::UI::ViewManagement::UISettings settings;
            auto accent = settings.GetColorValue(winrt::Windows::UI::ViewManagement::UIColorType::Accent);
            xaml::Media::SolidColorBrush fill(accent);
            xaml::Media::SolidColorBrush lighter(accent), dimmer(accent);
            lighter.Opacity(0.9);
            dimmer.Opacity(0.8);
            auto words = solidBrush(0xFFFFFFFFu);
            button.Background(fill);
            button.Foreground(words);
            keepToggleKeys(resources, ToggleKeyGroup::Background, fill, lighter, dimmer, fresh);
            keepToggleKeys(resources, ToggleKeyGroup::Foreground, words, words, words, fresh);
        } else if (kind == 3 || kind == 4) {
            button.Style(minimalToggleStyle(kind == 4));
        } else if (!fresh) {
            button.ClearValue(xaml::FrameworkElement::StyleProperty());
        }
    } catch (...) {
        report("styling a button");
    }
}

extern "C" void swiftomniui_winui_button_invoke(SwiftOmniUIObjectRef handle) {
    try {
        pattern<provider::IToggleProvider>(
            as<primitives::ToggleButton>(handle), PatternInterface::Toggle).Toggle();
    } catch (...) {
        report("pressing a button");
    }
}

namespace {
    struct ButtonShortcutEntry {
        winrt::weak_ref<primitives::ToggleButton> button;
        int64_t view = 0;
        int32_t key = 0;
        int32_t modifiers = 0;
    };

    struct MenuShortcutItem {
        int32_t key = 0;
        int32_t modifiers = 0;
        int32_t item = 0;
    };

    struct MenuShortcutEntry {
        winrt::weak_ref<xaml::FrameworkElement> owner;
        int64_t view = 0;
        std::vector<MenuShortcutItem> items;
    };

    std::vector<ButtonShortcutEntry> buttonShortcuts;
    std::vector<MenuShortcutEntry> menuShortcuts;

    int32_t fallbackAsciiVirtualKey(uint32_t scalar) {
        if (scalar >= 'a' && scalar <= 'z') return static_cast<int32_t>(scalar - 'a' + 'A');
        if (scalar >= 'A' && scalar <= 'Z') return static_cast<int32_t>(scalar);
        if (scalar >= '0' && scalar <= '9') return static_cast<int32_t>(scalar);
        switch (scalar) {
        case '.': return VK_OEM_PERIOD;
        case ',': return VK_OEM_COMMA;
        case '-': return VK_OEM_MINUS;
        case '=': return VK_OEM_PLUS;
        case ';': return VK_OEM_1;
        case '/': return VK_OEM_2;
        case '`': return VK_OEM_3;
        case '[': return VK_OEM_4;
        case '\\': return VK_OEM_5;
        case ']': return VK_OEM_6;
        case '\'': return VK_OEM_7;
        default: return 0;
        }
    }

    bool matchesShortcutKey(int32_t registered, int32_t pressed) {
        if (registered == pressed) return true;
        if (registered == VK_OEM_PERIOD && pressed == VK_DECIMAL) return true;
        return false;
    }

    bool inWindowAndVisible(xaml::FrameworkElement const &element, xaml::XamlRoot const &root) {
        if (!element.IsLoaded() || element.XamlRoot() != root) return false;
        for (xaml::DependencyObject at = element; at; at = xaml::Media::VisualTreeHelper::GetParent(at)) {
            if (auto ui = at.try_as<xaml::UIElement>(); ui && ui.Visibility() != xaml::Visibility::Visible) {
                return false;
            }
        }
        return true;
    }
}

namespace swiftomniui {
    void registerMenuShortcuts(xaml::FrameworkElement const &owner, int64_t view,
                               int32_t const *keys, int32_t const *modifiers,
                               int32_t const *items, int32_t count) {
        menuShortcuts.erase(std::remove_if(menuShortcuts.begin(), menuShortcuts.end(),
            [view](MenuShortcutEntry const &entry) {
                return entry.view == view || !entry.owner.get();
            }), menuShortcuts.end());
        if (!keys || !modifiers || !items || count <= 0) return;
        MenuShortcutEntry entry{winrt::make_weak(owner), view, {}};
        entry.items.reserve(static_cast<size_t>(count));
        for (int32_t at = 0; at < count; ++at) {
            if (keys[at] == 0) continue;
            entry.items.push_back({keys[at], modifiers[at], items[at]});
        }
        if (!entry.items.empty()) menuShortcuts.push_back(std::move(entry));
    }

    std::string registeredButtonShortcut(primitives::ToggleButton const &button) {
        std::string route;
        for (auto const &entry : buttonShortcuts) {
            auto target = entry.button.get();
            if (!target || target != button) continue;
            // Reject a stale additional route rather than describing only the newest one.
            if (!route.empty()) return "multiple";
            route = std::to_string(entry.key) + "," + std::to_string(entry.modifiers);
        }
        return route;
    }

    bool dispatchWindowShortcut(controls::Grid const &windowRoot, int64_t windowNumber,
                                xaml::Input::KeyRoutedEventArgs const &args) {
        if (args.Handled()) return false;
        auto key = static_cast<int32_t>(args.Key());
        if (key == VK_PROCESSKEY || key == 0) {
            key = static_cast<int32_t>(args.OriginalKey());
        }
        if (key == 0 || key == VK_CONTROL || key == VK_LCONTROL || key == VK_RCONTROL
            || key == VK_SHIFT || key == VK_LSHIFT || key == VK_RSHIFT
            || key == VK_MENU || key == VK_LMENU || key == VK_RMENU
            || key == VK_LWIN || key == VK_RWIN) {
            return false;
        }
        if ((GetKeyState(VK_LWIN) & 0x8000) || (GetKeyState(VK_RWIN) & 0x8000)) return false;

        int32_t modifiers = 0;
        if (GetKeyState(VK_CONTROL) & 0x8000) modifiers |= 1;
        if (GetKeyState(VK_MENU) & 0x8000) modifiers |= 2;
        if (GetKeyState(VK_SHIFT) & 0x8000) modifiers |= 4;

        auto root = windowRoot.XamlRoot();
        if (!root) return false;

        // Bare (no Ctrl/Alt) keys must not steal typing from text inputs,
        // except Escape (.cancelAction) and single-line Return (.defaultAction).
        if ((modifiers & 3) == 0 && key != VK_ESCAPE) {
            auto focused = xaml::Input::FocusManager::GetFocusedElement(root).try_as<xaml::DependencyObject>();
            for (auto at = focused; at; at = xaml::Media::VisualTreeHelper::GetParent(at)) {
                if (auto box = at.try_as<controls::TextBox>()) {
                    if (key == VK_RETURN && !box.AcceptsReturn()) break;
                    return false;
                }
                if (at.try_as<controls::PasswordBox>()) {
                    if (key == VK_RETURN) break;
                    return false;
                }
                if (at.try_as<controls::RichEditBox>()) return false;
            }
        }

        // Check button shortcuts in reverse registration order so topmost
        // controls (such as buttons inside an active sheet) take priority.
        for (auto it = buttonShortcuts.rbegin(); it != buttonShortcuts.rend(); ++it) {
            if (it->modifiers != modifiers || !matchesShortcutKey(it->key, key)) continue;
            auto target = it->button.get();
            if (!target || !target.IsEnabled() || !inWindowAndVisible(target, root)) continue;
            auto view = it->view;
            args.Handled(true);
            pattern<provider::IToggleProvider>(target, PatternInterface::Toggle).Toggle();
            callbacks.clicked(view);
            return true;
        }

        for (auto it = menuShortcuts.rbegin(); it != menuShortcuts.rend(); ++it) {
            auto owner = it->owner.get();
            if (!owner || !inWindowAndVisible(owner, root)) continue;
            for (auto const &item : it->items) {
                if (item.modifiers != modifiers || !matchesShortcutKey(item.key, key)) continue;
                auto view = it->view;
                auto chosen = item.item;
                args.Handled(true);
                callbacks.menuChosen(view, chosen);
                return true;
            }
        }

        // Built-in macOS-anchored standard shortcuts (only when no button or menu claimed the key):
        // Ctrl+N (newWindow=1), Ctrl+, (openSettings=2), Ctrl+W (closeWindow=3),
        // Ctrl+Q (quitApp=4), Ctrl+M (minimizeWindow=5),
        // Ctrl+Alt+S (toggleSidebar=6), Ctrl+Alt+F (toggleFullscreen=7).
        if (callbacks.windowShortcut) {
            int32_t standard = 0;
            if (modifiers == 1) {
                switch (key) {
                case 'N': standard = 1; break;
                case VK_OEM_COMMA: standard = 2; break;
                case 'W': standard = 3; break;
                case 'Q': standard = 4; break;
                case 'M': standard = 5; break;
                default: break;
                }
            } else if (modifiers == 3) {
                switch (key) {
                case 'S': standard = 6; break;
                case 'F': standard = 7; break;
                default: break;
                }
            }
            if (standard != 0 && callbacks.windowShortcut(windowNumber, standard)) {
                args.Handled(true);
                return true;
            }
        }

        return false;
    }
}

extern "C" int32_t swiftomniui_winui_shortcut_key(uint32_t scalar, int32_t *modifiers) {
    if (scalar > 0xffff || (scalar >= 0xd800 && scalar <= 0xdfff)) return 0;
    auto mapped = VkKeyScanExW(static_cast<wchar_t>(scalar), GetKeyboardLayout(0));
    if (mapped == -1) return fallbackAsciiVirtualKey(scalar);
    auto shift = (static_cast<uint16_t>(mapped) >> 8) & 0xff;
    if (modifiers) {
        if (shift & 1) *modifiers |= 4; // Shift
        if (shift & 2) *modifiers |= 1; // Control
        if (shift & 4) *modifiers |= 2; // Alt (Menu)
    }
    return mapped & 0xff;
}

extern "C" void swiftomniui_winui_button_set_shortcut(SwiftOmniUIObjectRef handle, int64_t view, int32_t key, int32_t modifiers) {
    try {
        auto button = as<primitives::ToggleButton>(handle);
        button.KeyboardAccelerators().Clear();
        buttonShortcuts.erase(std::remove_if(buttonShortcuts.begin(), buttonShortcuts.end(),
            [view](ButtonShortcutEntry const &entry) {
                return entry.view == view || !entry.button.get();
            }), buttonShortcuts.end());
        if (key == 0) return;
        buttonShortcuts.push_back({winrt::make_weak(button), view, key, modifiers});
    } catch (...) {
        report("setting a button's shortcut");
    }
}
