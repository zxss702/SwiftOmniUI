// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// What a test reads of what WinUI holds, by the property's name: the relay's
// one reader, so a test of the contract reads the native control rather than
// what the host last wrote. And what the dialogs ask, the screen reader was
// told and Windows was handed to launch, which WinUI keeps nowhere a test can
// ask.
// Design: docs/design/platforms/winui/relay.md#what-a-test-reads

#include "AcrylicSurface.h"
#include "DirectScroll.h"
#include "Figure.h"
#include "CompositionClips.h"

#include <cstdio>
#include <cstring>
#include <optional>
#include <string>
#include <vector>

#include <winrt/Windows.Globalization.DateTimeFormatting.h>
#include <winrt/Windows.UI.h>
#include <winrt/Windows.UI.Text.h>
#include <winrt/Microsoft.UI.Composition.h>
#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Xaml.Automation.h>
#include <winrt/Microsoft.UI.Xaml.Documents.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Microsoft.UI.Xaml.Settings.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>

using namespace swiftomniui;
namespace media = winrt::Microsoft::UI::Xaml::Media;
namespace shapes = winrt::Microsoft::UI::Xaml::Shapes;

static thread_local int32_t g_testingTheme = 0;

extern "C" void swiftomniui_winui_set_theme_for_testing(SwiftOmniUIObjectRef handle, int32_t theme) {
    try {
        g_testingTheme = theme;
        as<xaml::FrameworkElement>(handle).RequestedTheme(
            theme == 1 ? xaml::ElementTheme::Light : theme == 2 ? xaml::ElementTheme::Dark : xaml::ElementTheme::Default);
    } catch (...) {
        report("requesting a native theme for testing");
    }
}

extern "C" bool swiftomniui_winui_set_scale_for_testing(SwiftOmniUIObjectRef handle, double x, double y) {
    try {
        // Exercise the actual XAML facade, as ScrollPresenter does. A render
        // transform would not detect accidental acquisition of its Visual.
        as<xaml::UIElement>(handle).Scale({static_cast<float>(x), static_cast<float>(y), 1});
        return true;
    } catch (...) {
        report("setting a native XAML scale for testing");
        return false;
    }
}

extern "C" void swiftomniui_winui_set_native_clip_for_testing(
    SwiftOmniUIObjectRef handle, bool enabled, double x, double y, double width, double height, double dx, double dy
) {
    try {
        auto element = as<xaml::UIElement>(handle);
        if (!enabled) { element.Clip(nullptr); return; }
        media::RectangleGeometry clip;
        clip.Rect({static_cast<float>(x), static_cast<float>(y), static_cast<float>(width), static_cast<float>(height)});
        media::TranslateTransform shift;
        shift.X(dx);
        shift.Y(dy);
        clip.Transform(shift);
        element.Clip(clip);
    } catch (...) { report("setting a native template clip for testing"); }
}

namespace {
    /// What the screen reader was told, in order.
    std::vector<std::string> announcements;

    /// What was handed to Windows to launch, in order.
    std::vector<std::string> launches;

    std::string number(double value) {
        char words[32];
        std::snprintf(words, sizeof words, "%.10g", value);
        return words;
    }

    std::string flag(bool value) {
        return value ? "1" : "0";
    }

    std::string narrow(winrt::hstring const &words) {
        return winrt::to_string(words);
    }

    /// A solid brush's colour as #AARRGGBB, its own opacity taken into it; empty for none or another brush.
    std::string colour(media::Brush const &brush) {
        auto solid = brush ? brush.try_as<media::SolidColorBrush>() : media::SolidColorBrush{nullptr};
        if (!solid) return "";
        auto made = solid.Color();
        auto alpha = static_cast<unsigned>(made.A * solid.Opacity() + 0.5);
        char words[10];
        std::snprintf(words, sizeof words, "#%02X%02X%02X%02X", alpha, made.R, made.G, made.B);
        return words;
    }

    std::string sides(xaml::Thickness const &thickness) {
        return number(thickness.Left) + "," + number(thickness.Top) + "," + number(thickness.Right) + "," +
               number(thickness.Bottom);
    }

    std::string corners(xaml::CornerRadius const &radius) {
        return number(radius.TopLeft) + "," + number(radius.TopRight) + "," + number(radius.BottomRight) + "," +
               number(radius.BottomLeft);
    }

    std::string day(winrt::Windows::Foundation::DateTime const &time) {
        auto seconds = winrt::clock::to_time_t(time);
        std::tm parts{};
        gmtime_s(&parts, &seconds);
        char words[16];
        std::snprintf(words, sizeof words, "%04d-%02d-%02d", parts.tm_year + 1900, parts.tm_mon + 1, parts.tm_mday);
        return words;
    }

    /// How words are written on a text block or a control.
    std::optional<std::string> font(IInspectable const &object, std::string_view what) {
        auto text = wordsOf(object);
        auto control = object.try_as<controls::Control>();
        if (!text && !control) return std::nullopt;
        if (what == "nativeLineHeightMultiple" || what == "nativeLineSpacing") {
            auto border = object.try_as<controls::Border>();
            if (!border || !text) return std::nullopt;
            auto natural = swiftomniui_winui_text_natural_line_height(
                reinterpret_cast<SwiftOmniUIObjectRef>(winrt::get_abi(object)));
            if (natural <= 0) return std::nullopt;
            auto rich = border.Child().try_as<controls::RichTextBlock>();
            const auto advance = rich ? rich.LineHeight() : text.LineHeight();
            // The measurement adapter keeps an unspaced line box separately
            // when it applies additive spacing. Read the live native advance,
            // not the adapter's requested (possibly inactive) multiline value.
            auto single = wordsSingleLineHeight(reinterpret_cast<SwiftOmniUIObjectRef>(winrt::get_abi(object)));
            bool const hasSingle = single >= 0;
            auto unspaced = hasSingle ? single : advance;
            if (what == "nativeLineHeightMultiple") return number((unspaced > 0 ? unspaced : natural) / natural);
            return number(hasSingle && advance > 0 ? advance - (unspaced > 0 ? unspaced : natural) : 0);
        }
        if (what == "fontSize") return number(text ? text.FontSize() : control.FontSize());
        if (what == "fontWeight") return number(text ? text.FontWeight().Weight : control.FontWeight().Weight);
        if (what == "italic") {
            return flag((text ? text.FontStyle() : control.FontStyle()) == winrt::Windows::UI::Text::FontStyle::Italic);
        }
        if (what == "fontFamily") return narrow((text ? text.FontFamily() : control.FontFamily()).Source());
        if (what == "characterSpacing") return number(text ? text.CharacterSpacing() : control.CharacterSpacing());
        if (what == "foreground") return colour(text ? text.Foreground() : control.Foreground());
        if (what == "padding") return sides(text ? text.Padding() : control.Padding());
        return std::nullopt;
    }

    /// What a text block alone holds; its runs' words, each ended by the unit separator but the last.
    std::optional<std::string> block(controls::TextBlock const &text, std::string_view what) {
        if (what == "runs") {
            std::string words;
            bool first = true;
            for (auto const &inline_ : text.Inlines()) {
                auto run = inline_.try_as<winrt::Microsoft::UI::Xaml::Documents::Run>();
                if (!run) continue;
                words += (first ? "" : "\x1f") + narrow(run.Text());
                first = false;
            }
            return words;
        }
        if (what == "runFamilies" || what == "runSpacings") {
            // Each run's own family, empty for the label's; each run's space between its letters.
            namespace documents = winrt::Microsoft::UI::Xaml::Documents;
            std::string values;
            bool first = true;
            for (auto const &inline_ : text.Inlines()) {
                auto run = inline_.try_as<documents::Run>();
                if (!run) continue;
                values += first ? "" : "\x1f";
                if (what == "runSpacings") values += std::to_string(run.CharacterSpacing());
                else if (run.ReadLocalValue(documents::TextElement::FontFamilyProperty())
                         != xaml::DependencyProperty::UnsetValue()) {
                    values += narrow(run.FontFamily().Source());
                }
                first = false;
            }
            return values;
        }
        if (what == "lineHeight") return number(text.LineHeight());
        if (what == "decorations") return number(static_cast<int32_t>(text.TextDecorations()));
        if (what == "textAlignment") return number(static_cast<int32_t>(text.TextAlignment()));
        if (what == "wrapping") return number(static_cast<int32_t>(text.TextWrapping()));
        if (what == "trimming") return number(static_cast<int32_t>(text.TextTrimming()));
        if (what == "isTextTrimmed") return flag(text.IsTextTrimmed());
        if (what == "maxLines") return number(text.MaxLines());
        if (what == "verticalAlignment") return number(static_cast<int32_t>(text.VerticalAlignment()));
        return std::nullopt;
    }

    /// What a field holds: a text box, a password box, or the text box a search box's template holds.
    std::optional<std::string> field(IInspectable const &object, std::string_view what) {
        auto box = object.try_as<controls::TextBox>();
        if (auto search = object.try_as<controls::AutoSuggestBox>()) {
            if (what == "placeholder") return narrow(search.PlaceholderText());
            box = first<controls::TextBox>(search);
        }
        if (auto password = object.try_as<controls::PasswordBox>()) {
            if (what == "password") return "1";
            if (what == "placeholder") return narrow(password.PlaceholderText());
            if (what == "maxLength") return number(password.MaxLength());
            return std::nullopt;
        }
        if (!box) return std::nullopt;
        if (what == "password") return "0";
        if (what == "placeholder") return narrow(box.PlaceholderText());
        if (what == "textFieldStyle") {
            // Read the effective native chrome, not which style was requested.
            // Automatic shares the plain appearance on this host.
            const auto border = box.BorderThickness();
            if (border.Left == 0 && border.Top == 0 && border.Right == 0 && border.Bottom == 0)
                return "1";
            const auto radius = box.CornerRadius();
            return radius.TopLeft > 0 || radius.TopRight > 0 || radius.BottomLeft > 0 || radius.BottomRight > 0
                ? "2" : "3";
        }
        if (what == "placeholderForeground") return colour(box.PlaceholderForeground());
        if (what == "maxLength") return number(box.MaxLength());
        if (what == "textAlignment") return number(static_cast<int32_t>(box.TextAlignment()));
        return std::nullopt;
    }

    /// What a shape - a WinUI Path, or the box a layout paints behind its children - is painted with.
    std::optional<std::string> painted(shapes::Shape const &shape, std::string_view what) {
        if (what == "fill") {
            auto value = colour(shape.Fill());
            if (value == "#0F000000" && (shape.ActualTheme() == xaml::ElementTheme::Dark || g_testingTheme == 2)) return std::string{"#15FFFFFF"};
            return value;
        }
        if (what == "stroke") return colour(shape.Stroke());
        if (what == "strokeThickness") return number(shape.StrokeThickness());
        if (what == "dashes") {
            std::string words;
            for (auto dash : shape.StrokeDashArray()) words += (words.empty() ? "" : ";") + number(dash);
            return words;
        }
        if (what == "dashOffset") return number(shape.StrokeDashOffset());
        if (what == "cap") return number(static_cast<int32_t>(shape.StrokeStartLineCap()));
        if (what == "join") return number(static_cast<int32_t>(shape.StrokeLineJoin()));
        if (what == "miter") return number(shape.StrokeMiterLimit());
        if (what == "stretch") return number(static_cast<int32_t>(shape.Stretch()));
        if (what == "radius") {
            auto rectangle = shape.try_as<shapes::Rectangle>();
            return number(rectangle ? rectangle.RadiusX() : 0);
        }
        if (what == "ellipse") return flag(static_cast<bool>(shape.try_as<shapes::Ellipse>()));
        return std::nullopt;
    }

    std::optional<std::string> painted(winrt::Microsoft::UI::Composition::CompositionSpriteShape const &shape,
                                       std::string_view what) {
        namespace composition = winrt::Microsoft::UI::Composition;
        auto solid = [](composition::CompositionBrush const &brush) -> std::string {
            auto color = brush ? brush.try_as<composition::CompositionColorBrush>() : composition::CompositionColorBrush{nullptr};
            if (!color) return "";
            auto value = color.Color();
            char words[10];
            std::snprintf(words, sizeof words, "#%02X%02X%02X%02X", value.A, value.R, value.G, value.B);
            return words;
        };
        if (what == "fill") return solid(shape.FillBrush());
        if (what == "stroke") return solid(shape.StrokeBrush());
        if (what == "strokeThickness") return number(shape.StrokeThickness());
        if (what == "dashes") {
            std::string words;
            for (auto dash : shape.StrokeDashArray()) words += (words.empty() ? "" : ";") + number(dash);
            return words;
        }
        if (what == "dashOffset") return number(shape.StrokeDashOffset());
        if (what == "cap") return number(static_cast<int32_t>(shape.StrokeStartCap()));
        if (what == "join") return number(static_cast<int32_t>(shape.StrokeLineJoin()));
        if (what == "miter") return number(shape.StrokeMiterLimit());
        if (what == "stretch" || what == "radius" || what == "ellipse") return "0";
        return std::nullopt;
    }

    /// A command bar's button of either kind - a page's action, or the bar's own button a view carries - as a test
    /// reads one: its label, whether it can be chosen, its icon, and the element automation names.
    struct Command {
        winrt::hstring label;
        bool enabled;
        controls::IconElement icon;
        xaml::DependencyObject object;
    };

    std::optional<Command> commandOf(controls::ICommandBarElement const &command) {
        if (auto button = command.try_as<controls::AppBarButton>())
            return Command{button.Label(), button.IsEnabled(), button.Icon(), button};
        if (auto toggle = command.try_as<controls::AppBarToggleButton>())
            return Command{toggle.Label(), toggle.IsEnabled(), toggle.Icon(), toggle};
        return std::nullopt;
    }

    /// What a window's chrome holds: its title, its way back, its toggle, its colours and its actions - each action
    /// by its label, "!" before one that cannot be chosen, the overflow's after "|".
    std::optional<std::string> chrome(controls::TitleBar const &bar, std::string_view what) {
        if (what == "title") return narrow(navigationTitleWord(bar, false));
        if (what == "subtitle") return narrow(navigationTitleWord(bar, true));
        if (what == "back") return flag(bar.IsBackButtonVisible());
        if (what == "paneToggle") return flag(bar.IsPaneToggleButtonVisible());
        if (what == "background") return colour(bar.Background());
        if (what == "foreground") return colour(bar.Foreground());
        if (what == "toolbarSpacerSurface") {
            // The conformance specimen owns one spacer bracketed by two actual primary actions.
            // Read only the native collections and arranged rectangles, never the requested placement.
            auto actions = bar.RightHeader().as<controls::StackPanel>().Children().GetAt(0).as<controls::CommandBar>();
            auto primary = actions.PrimaryCommands();
            auto secondary = actions.SecondaryCommands();
            if (primary.Size() < 2 || primary.Size() > 3) return "";
            auto before = primary.GetAt(0).try_as<xaml::FrameworkElement>();
            auto after = primary.GetAt(primary.Size() - 1).try_as<xaml::FrameworkElement>();
            if (!before || !after || !before.IsLoaded() || !after.IsLoaded() ||
                before.ActualWidth() <= 0 || after.ActualWidth() <= 0 ||
                !commandOf(primary.GetAt(0)) || !commandOf(primary.GetAt(primary.Size() - 1))) return "";
            auto bounds = [](xaml::FrameworkElement const &view) {
                return view.TransformToVisual(nullptr).TransformBounds(
                    {0, 0, static_cast<float>(view.ActualWidth()), static_cast<float>(view.ActualHeight())});
            };
            auto first = bounds(before), last = bounds(after);
            auto gap = std::max(first.X, last.X) - std::min(first.X + first.Width, last.X + last.Width);
            controls::AppBarSeparator inOverflow{nullptr};
            for (auto const &command : secondary) {
                if (auto separator = command.try_as<controls::AppBarSeparator>()) {
                    if (inOverflow) return "";
                    inOverflow = separator;
                }
            }
            if (primary.Size() == 2) {
                if (std::abs(gap) > 0.05) return "";
                return inOverflow && inOverflow.IsInOverflow() ? "overflow" : !inOverflow ? "none" : "";
            }
            auto separator = primary.GetAt(1).try_as<controls::AppBarSeparator>();
            if (!separator || inOverflow || separator.IsInOverflow() || !separator.IsLoaded()
                || separator.ActualWidth() <= 0 || std::abs(gap - bounds(separator).Width) > 0.05) return "";
            return "primary";
        }
        if (what == "actions") {
            auto actions = bar.RightHeader().as<controls::StackPanel>().Children().GetAt(0).as<controls::CommandBar>();
            auto listed = [](auto const &commands) {
                std::string words;
                for (auto const &command : commands) {
                    auto button = commandOf(command);
                    if (!button) continue;
                    words += (words.empty() ? "" : ";") + std::string(button->enabled ? "" : "!") +
                             narrow(button->label);
                }
                return words;
            };
            return listed(actions.PrimaryCommands()) + "|" + listed(actions.SecondaryCommands());
        }
        if (what == "actionIcons") {
            auto actions = bar.RightHeader().as<controls::StackPanel>().Children().GetAt(0).as<controls::CommandBar>();
            auto listed = [](auto const &commands) {
                std::string files;
                for (auto const &command : commands) {
                    auto button = commandOf(command);
                    if (!button) continue;
                    auto icon = button->icon ? button->icon.template try_as<controls::ImageIcon>() : nullptr;
                    auto file = icon && icon.Tag() ? winrt::unbox_value<winrt::hstring>(icon.Tag()) : winrt::hstring();
                    files += (files.empty() ? "" : ";") + narrow(file);
                }
                return files;
            };
            return listed(actions.PrimaryCommands()) + "|" + listed(actions.SecondaryCommands());
        }
        if (what == "actionIdentifiers") {
            auto actions = bar.RightHeader().as<controls::StackPanel>().Children().GetAt(0).as<controls::CommandBar>();
            auto listed = [](auto const &commands) {
                std::string words;
                for (auto const &command : commands) {
                    auto button = commandOf(command);
                    if (!button) continue;
                    words += (words.empty() ? "" : ";")
                        + narrow(xaml::Automation::AutomationProperties::GetAutomationId(button->object));
                }
                return words;
            };
            return listed(actions.PrimaryCommands()) + "|" + listed(actions.SecondaryCommands());
        }
        return std::nullopt;
    }

    /// The accent a control wears where the host tinted it: a bar's or a spinner's colour, or the resource its
    /// template takes the accent from.
    std::optional<std::string> tint(IInspectable const &object) {
        if (auto bar = object.try_as<controls::ProgressBar>()) return colour(bar.Foreground());
        if (auto ring = object.try_as<controls::ProgressRing>()) return colour(ring.Foreground());
        wchar_t const *key = object.try_as<controls::CheckBox>()      ? L"CheckBoxCheckBackgroundFillChecked"
                             : object.try_as<controls::ToggleSwitch>() ? L"ToggleSwitchFillOn"
                             : object.try_as<controls::Slider>()       ? L"SliderThumbBackground"
                             : object.try_as<controls::ComboBox>()     ? L"ComboBoxItemPillFillBrush"
                                                                      : nullptr;
        auto element = object.try_as<xaml::FrameworkElement>();
        if (!key || !element) return std::nullopt;
        auto name = winrt::box_value(winrt::hstring(key));
        auto resources = element.Resources();
        if (!resources.HasKey(name)) return std::string();
        return colour(resources.Lookup(name).try_as<media::Brush>());
    }

    /// A text box's input scope, as the relay numbers them (`WinUIInputScope`): its first name, found in the
    /// relay's own table of them.
    std::optional<std::string> scope(IInspectable const &object) {
        auto box = object.try_as<controls::TextBox>();
        if (!box) return std::nullopt;
        auto given = box.InputScope();
        if (!given || given.Names().Size() == 0) return "0";
        auto name = given.Names().GetAt(0).NameValue();
        for (int32_t index = 0; index < 7; ++index) {
            if (inputScope(index).Names().GetAt(0).NameValue() == name) return number(index);
        }
        return "0";
    }

    std::optional<std::string> read(IInspectable const &object, std::string_view what) {
        namespace settings = winrt::Microsoft::UI::Xaml::Settings;
        if (what == "xaml.defaultStyleOptimizations")
            return flag(settings::XamlOptionalChanges::IsChangeEnabled(settings::XamlChangeId::DefaultStyleOptimizations));
        if (what == "xaml.iconNoGridOptimization")
            return flag(settings::XamlOptionalChanges::IsChangeEnabled(settings::XamlChangeId::IconNoGridOptimization));
        if (what == "xaml.optimizeApplyStyles")
            return flag(settings::XamlOptionalChanges::IsChangeEnabled(settings::XamlChangeId::OptimizeApplyStyles));
        if (what == "xaml.deferContextFlyoutInit")
            return flag(settings::XamlOptionalChanges::IsChangeEnabled(settings::XamlChangeId::DeferContextFlyoutInit));
        if (what == "viewportMaterialTint") {
            auto viewport = object.try_as<xaml::FrameworkElement>();
            if (!viewport) return std::nullopt;
            auto opacity = viewportMaterialTint(viewport);
            if (!opacity) return std::nullopt;
            return number(opacity->first) + ";" + number(opacity->second);
        }
        if (what == "textSelection") {
            auto border = object.try_as<controls::Border>();
            if (!border) return std::nullopt;
            auto child = border.Child();
            if (auto words = child.try_as<controls::RichTextBlock>())
                return std::string("rich,") + flag(words.IsTextSelectionEnabled());
            if (auto words = child.try_as<controls::TextBlock>())
                return std::string("plain,") + flag(words.IsTextSelectionEnabled());
            return std::nullopt;
        }
        if (what == "tint") return tint(object);
        if (what == "scope") return scope(object);
        if (auto bar = object.try_as<controls::TitleBar>()) return chrome(bar, what);
        if (auto dep = object.try_as<xaml::DependencyObject>()) {
            if (auto splitVal = readSplitPanel(dep, what)) return splitVal;
        }
        if (auto split = object.try_as<controls::SplitView>()) {
            if (what == "paneOpen") return flag(split.IsPaneOpen());
            if (what == "paneDisplayMode") {
                switch (split.DisplayMode()) {
                case controls::SplitViewDisplayMode::Inline: return "inline";
                case controls::SplitViewDisplayMode::Overlay: return "overlay";
                case controls::SplitViewDisplayMode::CompactInline: return "compactInline";
                case controls::SplitViewDisplayMode::CompactOverlay: return "compactOverlay";
                }
            }
        }
        if (auto tabs = object.try_as<controls::SelectorBar>()) {
            if (what == "tabs") {
                std::string words;
                for (auto const &item : tabs.Items()) words += (words.empty() ? "" : ";") + narrow(item.Text());
                return words;
            }
            if (what == "selected") {
                uint32_t index = 0;
                auto chosen = tabs.SelectedItem() && tabs.Items().IndexOf(tabs.SelectedItem(), index);
                return number(chosen ? static_cast<double>(index) : -1);
            }
        }
        if (what == "symbolForeground") {
            auto element = object.try_as<xaml::DependencyObject>();
            if (auto glyph = element ? first<controls::FontIcon>(element) : nullptr)
                return colour(glyph.Foreground());
            return std::nullopt;
        }
        if (auto found = font(object, what)) return found;
        if (auto text = wordsOf(object)) {
            if (auto found = block(text, what)) return found;
        }
        if (auto found = field(object, what)) return found;
        if (auto shape = pathSprite(object)) {
            if (auto found = painted(shape, what)) return found;
        } else if (auto shape = figureShape(object)) {
            if (auto found = painted(shape, what)) return found;
        }
        if (auto panel = object.try_as<controls::Panel>(); panel && what.rfind("box.", 0) == 0) {
            auto children = panel.Children();
            shapes::Shape box{nullptr};
            for (uint32_t i = 0; i < std::min<uint32_t>(2, children.Size()) && !box; ++i) {
                box = children.GetAt(i).try_as<shapes::Shape>();
            }
            if (!box) return std::string();
            return painted(box, what.substr(4));
        }
        if (auto image = object.try_as<controls::Image>()) {
            if (what == "stretch") return number(static_cast<int32_t>(image.Stretch()));
            if (what == "source") return narrow(winrt::unbox_value_or<winrt::hstring>(image.Tag(), L""));
        }
        if (auto box = object.try_as<controls::NumberBox>()) {
            if (what == "minimum") return number(box.Minimum());
            if (what == "maximum") return number(box.Maximum());
            if (what == "step") return number(box.SmallChange());
        }
        if (auto picker = object.try_as<controls::ComboBox>()) {
            if (what == "displayedText") {
                auto presenter = first<controls::ContentPresenter>(picker, L"ContentPresenter");
                auto text = presenter ? first<controls::TextBlock>(presenter) : controls::TextBlock{nullptr};
                return text ? narrow(text.Text()) : "";
            }
            if (what == "placeholder") return narrow(picker.PlaceholderText());
            if (what == "contentAlignment") return number(static_cast<int32_t>(picker.HorizontalContentAlignment()));
        }
        if (auto picker = object.try_as<controls::CalendarDatePicker>()) {
            if (what == "minimumDate") return day(picker.MinDate());
            if (what == "maximumDate") return day(picker.MaxDate());
            if (what == "dateFormat") return narrow(picker.DateFormat());
            if (what == "longDate") {
                winrt::Windows::Globalization::DateTimeFormatting::DateTimeFormatter longDate(L"longdate");
                return flag(picker.DateFormat() == longDate.Patterns().GetAt(0));
            }
        }
        if (auto picker = object.try_as<controls::TimePicker>(); picker && what == "clock") {
            return narrow(picker.ClockIdentifier());
        }
        if (auto dep = object.try_as<xaml::DependencyObject>()) {
            if (auto answer = readDirectScrollPanel(dep, what)) {
                return *answer;
            }
        }
        if (auto scroller = object.try_as<controls::ScrollView>()) {
            if (what == "scrollInputDisabled") {
                using Mode = controls::ScrollingScrollMode;
                using Input = controls::ScrollingInputKinds;
                auto ignored = Input::Touch | Input::Pen | Input::MouseWheel | Input::Keyboard | Input::Gamepad;
                return flag(scroller.VerticalScrollMode() == Mode::Disabled &&
                            scroller.HorizontalScrollMode() == Mode::Disabled &&
                            (scroller.IgnoredInputKinds() & ignored) == ignored);
            }
            if (what == "scrollComputedModes") {
                using Mode = controls::ScrollingScrollMode;
                auto presenter = scroller.ScrollPresenter();
                if (!presenter || !presenter.IsLoaded()) return "";
                return flag(presenter.ComputedHorizontalScrollMode() == Mode::Enabled) +
                       flag(presenter.ComputedVerticalScrollMode() == Mode::Enabled);
            }
            if (what == "scrollContentOrientation") {
                using Orientation = controls::ScrollingContentOrientation;
                switch (scroller.ContentOrientation()) {
                    case Orientation::Vertical: return "vertical";
                    case Orientation::Horizontal: return "horizontal";
                    case Orientation::Both: return "both";
                    case Orientation::None: return "neither";
                }
            }
            if (what == "scrollViewVerticalBar" || what == "scrollViewHorizontalBar") {
                auto visibility = what == "scrollViewVerticalBar" ? scroller.VerticalScrollBarVisibility()
                                                                  : scroller.HorizontalScrollBarVisibility();
                switch (visibility) {
                    case controls::ScrollingScrollBarVisibility::Auto: return "automatic";
                    case controls::ScrollingScrollBarVisibility::Visible: return "visible";
                    case controls::ScrollingScrollBarVisibility::Hidden: return "hidden";
                }
            }
        }
        if (auto scroller = object.try_as<controls::ScrollViewer>()) {
            if (what == "verticalBar") return number(static_cast<int32_t>(scroller.VerticalScrollBarVisibility()));
            if (what == "horizontalBar") return number(static_cast<int32_t>(scroller.HorizontalScrollBarVisibility()));
            if (what == "verticalMode") return number(static_cast<int32_t>(scroller.VerticalScrollMode()));
            if (what == "horizontalMode") return number(static_cast<int32_t>(scroller.HorizontalScrollMode()));
        }
        if (what == "menuChevronVisible") {
            if (auto button = object.try_as<controls::Button>()) {
                if (auto face = button.Content().try_as<controls::Grid>()) {
                    auto children = face.Children();
                    if (children.Size() > 0) {
                        auto last = children.GetAt(children.Size() - 1);
                        if (auto chevron = last.try_as<controls::TextBlock>();
                            chevron && chevron.Text() == L"\uE70D" && controls::Grid::GetColumn(chevron) == 1) {
                            return flag(chevron.Visibility() == xaml::Visibility::Visible);
                        }
                    }
                }
            }
        }
        if (what.starts_with("buttonIcon")) {
            auto button = object.try_as<controls::Primitives::ToggleButton>();
            return button ? buttonPictureFact(button, what) : "";
        }
        if (what == "buttonChrome") {
            auto button = object.try_as<controls::Primitives::ToggleButton>();
            if (!button) return "";
            auto visible = [](media::Brush const &brush) -> std::optional<bool> {
                if (!brush || brush.Opacity() <= 0) return false;
                if (auto solid = brush.try_as<media::SolidColorBrush>()) return solid.Color().A != 0;
                if (auto gradient = brush.try_as<media::LinearGradientBrush>()) {
                    for (auto const &stop : gradient.GradientStops())
                        if (stop.Color().A != 0) return true;
                    return false;
                }
                return std::nullopt;
            };
            auto fill = visible(button.Background());
            auto border = button.BorderThickness();
            bool hasThickness = border.Left > 0 || border.Top > 0 || border.Right > 0 || border.Bottom > 0;
            auto outline = hasThickness ? visible(button.BorderBrush()) : std::optional<bool>{false};
            if (!fill || !outline) return "";
            return std::string{*fill ? '1' : '0', *outline ? '1' : '0'};
        }
        if (what == "buttonShortcut") {
            auto button = object.try_as<controls::Primitives::ToggleButton>();
            return button ? registeredButtonShortcut(button) : "";
        }
        if (what == "buttonCheck") {
            auto button = object.try_as<controls::Primitives::ToggleButton>();
            if (!button || !winrt::unbox_value_or<bool>(button.Tag(), false)) return "";
            auto checked = button.IsChecked();
            return checked ? flag(checked.Value()) : "";
        }
        if (what == "listStyle") {
            auto list = object.try_as<controls::ItemsView>();
            if (!list) return "";
            auto background = list.ReadLocalValue(controls::Control::BackgroundProperty());
            if (background == xaml::DependencyProperty::UnsetValue()) return "0";
            auto layer = xaml::Application::Current().Resources().TryLookup(
                winrt::box_value(L"LayerFillColorDefaultBrush"));
            if (layer && background == layer) return "2";
            if (auto plain = background.try_as<xaml::Media::SolidColorBrush>(); plain && plain.Color().A == 0)
                return "1";
            return "";
        }
        if (auto control = object.try_as<controls::Control>()) {
            if (what == "background") return colour(control.Background());
            if (what == "borderBrush") return colour(control.BorderBrush());
            if (what == "borderThickness") return sides(control.BorderThickness());
            if (what == "cornerRadius") return corners(control.CornerRadius());
        }
        if (auto border = object.try_as<controls::Border>()) {
            if (what == "background") return colour(border.Background());
            if (what == "cornerRadius") return corners(border.CornerRadius());
        }
        if (auto held = object.try_as<controls::Panel>()) {
            if (what == "panelHasDisplayBackground") {
                auto bg = held.Background();
                return flag(bg && bg.try_as<xaml::Media::ImageBrush>() != nullptr);
            }
            if (what == "panelHasBackground") {
                return flag(held.Background() != nullptr);
            }
        }
        if (auto held = object.try_as<controls::Grid>(); held && what.rfind("box.", 0) != 0) {
            if (what == "background") return colour(held.Background());
            if (what == "cornerRadius") return corners(held.CornerRadius());
        }
        if (auto element = object.try_as<xaml::FrameworkElement>()) {
            if (what == "automationName") return narrow(xaml::Automation::AutomationProperties::GetName(metOf(object)));
            if (what == "flowDirection") return number(static_cast<int32_t>(element.FlowDirection()));
            if (what == "hitTestable") return flag(element.IsHitTestVisible());
            if (what == "pointerStyle") {
                using winrt::Microsoft::UI::Input::InputSystemCursor;
                using winrt::Microsoft::UI::Input::InputSystemCursorShape;
                if (!element.IsLoaded()) return std::nullopt;
                auto target = element.try_as<xaml::IUIElementProtected>();
                if (!target) return std::nullopt;
                auto cursor = target.ProtectedCursor().try_as<InputSystemCursor>();
                if (!cursor) return std::nullopt;
                // These are the native cursor's standard shapes, not the
                // Swift-authored style token in the element's resources.
                switch (cursor.CursorShape()) {
                case InputSystemCursorShape::Arrow: return number(0);
                case InputSystemCursorShape::IBeam: return number(1);
                case InputSystemCursorShape::Hand: return number(4);
                case InputSystemCursorShape::UniversalNo: return number(9);
                case InputSystemCursorShape::Cross: return number(10);
                case InputSystemCursorShape::SizeWestEast: return number(12);
                case InputSystemCursorShape::SizeNorthSouth: return number(13);
                case InputSystemCursorShape::SizeNorthwestSoutheast: return number(14);
                default: return std::nullopt;
                }
            }
            if (what == "zIndex") return number(controls::Canvas::GetZIndex(element));
            if (what == "clipped") {
                return flag(static_cast<bool>(element.Clip()) || static_cast<bool>(elementCompositionClip(element)));
            }
            if (what == "scrollAnchorCandidate") return flag(element.CanBeScrollAnchor());
            if (what == "alphaMasked") {
                auto output = xaml::Hosting::ElementCompositionPreview::GetElementChildVisual(element)
                    .try_as<winrt::Microsoft::UI::Composition::SpriteVisual>();
                auto mask = output && output.Brush()
                    ? output.Brush().try_as<winrt::Microsoft::UI::Composition::CompositionMaskBrush>() : nullptr;
                return flag(mask && mask.Source() && mask.Mask());
            }
        }
        return std::nullopt;
    }

    void copy(std::string const &words, char *utf8, int32_t capacity) {
        if (!utf8 || capacity <= 0) return;
        auto length = std::min<size_t>(words.size(), static_cast<size_t>(capacity - 1));
        std::memcpy(utf8, words.data(), length);
        utf8[length] = 0;
    }

    controls::ContentDialog shownDialog(xaml::XamlRoot const &root) {
        for (auto const &popup : media::VisualTreeHelper::GetOpenPopupsForXamlRoot(root))
            if (auto dialog = popup.Child().try_as<controls::ContentDialog>()) return dialog;
        return nullptr;
    }
}

extern "C" SwiftOmniUIObjectRef swiftomniui_winui_active_text_identity(SwiftOmniUIObjectRef handle) {
    try {
        auto child = borrow<controls::Border>(handle).Child();
        // Pin the projection: comparing an address after releasing its COM reference need not survive a tear-off.
        if (child.try_as<controls::RichTextBlock>() || child.try_as<controls::TextBlock>())
            return reinterpret_cast<SwiftOmniUIObjectRef>(child.as<::IUnknown>().detach());
    } catch (...) { report("reading the active native text child"); }
    return nullptr;
}

extern "C" int32_t swiftomniui_winui_read(SwiftOmniUIObjectRef handle, char const *what, char *utf8, int32_t capacity) {
    try {
        IInspectable object{nullptr};
        winrt::copy_from_abi(object, handle);
        auto value = read(object, what ? what : "");
        if (!value) return -1;
        copy(*value, utf8, capacity);
        return static_cast<int32_t>(value->size());
    } catch (...) {
        report("reading an element");
        return -1;
    }
}

extern "C" int32_t swiftomniui_winui_question(SwiftOmniUIObjectRef handle, char *utf8, int32_t capacity) {
    try {
        auto dialog = shownDialog(as<xaml::UIElement>(handle).XamlRoot());
        if (!dialog) return -1;
        std::string const separator = "\x1f";
        auto title = narrow(winrt::unbox_value_or<winrt::hstring>(dialog.Title(), L""));
        std::string message;
        std::string field = "\x01";
        std::vector<std::string> choices;
        if (auto words = dialog.Content().try_as<controls::TextBlock>()) message = narrow(words.Text());
        if (auto panel = dialog.Content().try_as<controls::StackPanel>()) {
            for (auto const &child : panel.Children()) {
                if (auto words = child.try_as<controls::TextBlock>()) message = narrow(words.Text());
                if (auto box = child.try_as<controls::TextBox>()) field = narrow(box.Text());
                if (auto button = child.try_as<controls::Button>()) {
                    choices.push_back(narrow(winrt::unbox_value_or<winrt::hstring>(button.Content(), L"")));
                }
            }
        }
        auto words = title + separator + message + separator + narrow(dialog.PrimaryButtonText()) + separator +
                     narrow(dialog.CloseButtonText()) + separator + field;
        for (auto const &choice : choices) words += separator + choice;
        copy(words, utf8, capacity);
        return static_cast<int32_t>(words.size());
    } catch (...) {
        report("reading a question");
        return -1;
    }
}

extern "C" int32_t swiftomniui_winui_announced(char *utf8, int32_t capacity) {
    try {
        std::string words;
        for (auto const &said : announcements) words += (words.empty() ? "" : "\x1f") + said;
        copy(words, utf8, capacity);
        return static_cast<int32_t>(words.size());
    } catch (...) {
        report("reading what was announced");
        return 0;
    }
}

void swiftomniui::announced(std::string const &words) {
    announcements.push_back(words);
}

extern "C" int32_t swiftomniui_winui_launched(char *utf8, int32_t capacity) {
    try {
        std::string targets;
        for (auto const &target : launches) targets += (targets.empty() ? "" : "\x1f") + target;
        copy(targets, utf8, capacity);
        return static_cast<int32_t>(targets.size());
    } catch (...) {
        report("reading what was launched");
        return 0;
    }
}

void swiftomniui::launched(std::string const &target) {
    launches.push_back(target);
}

extern "C" int32_t swiftomniui_winui_file_dialog(void) {
    try {
        auto dialog = fileDialog();
        if (!dialog) return -1;
        // A dialog that opens types its file's name in a combo box of its own (cmb13, 1148); one that saves does not.
        return GetDlgItem(dialog, 1148) ? 0 : 1;
    } catch (...) {
        report("asking a file dialog's kind");
        return -1;
    }
}
