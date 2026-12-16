// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// What the relay's files share: the projection, the host's callbacks, and the
// three ways a handle crosses. No C++ exception leaves a function of the relay.
// Design: docs/design/platforms/winui/relay.md#the-c-surface
#pragma once

#define NOMINMAX
#include <windows.h>
#include <unknwn.h>
// winbase.h's macro would rewrite a WinRT method of the same name.
#undef GetCurrentTime

#include <cstdio>
#include <chrono>
#include <functional>
#include <string>
#include <string_view>

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.Numerics.h>
#include <winrt/Microsoft.UI.Xaml.h>
#include <winrt/Microsoft.UI.Xaml.Controls.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>

#include "CSwiftOmniUIWinUI.h"

namespace swiftomniui {
    namespace xaml = winrt::Microsoft::UI::Xaml;
    namespace controls = winrt::Microsoft::UI::Xaml::Controls;
    using winrt::Windows::Foundation::IInspectable;
    inline constexpr std::chrono::milliseconds navigationSlideDuration{450};
    winrt::hstring navigationTitleWord(controls::TitleBar const &bar, bool subtitle);
    bool hasSelectionInteraction(int64_t view);

    /// The host's callbacks, set once by run or embed.
    extern SwiftOmniUIWinUICallbacks callbacks;

    // Finish resizing retained text controls after the outer SOUI panel has
    // given every sibling its slot, within the same native layout pass.
    struct EditorLayoutPass {
        EditorLayoutPass();
        ~EditorLayoutPass();
        EditorLayoutPass(EditorLayoutPass const &) = delete;
        EditorLayoutPass &operator=(EditorLayoutPass const &) = delete;
    };

    /// Runs `work` on the UI thread, in its turn; from any thread.
    void post(void (*work)());

    /// Runs `work` on the UI thread, in its turn; from any thread - what a WinRT operation ending beside it hands back.
    void runOnUIThread(std::function<void()> work);

    /// WinUI's own brush for a brush as the host hands it; null for none.
    xaml::Media::Brush brush(SwiftOmniUIBrush const &brush);

    /// Whether the view numbered `view` listens for taps; and a press assistive technology made on it, told as
    /// a tap.
    bool hearsTaps(int64_t view);
    bool hasContextMenu(int64_t view);
    void press(int64_t view);

    /// Whether the keyboard's focus is on `element` or on what stands in it.
    bool holdsFocus(xaml::UIElement const &element);

    /// Registers a menu owner's window-level keyboard shortcuts and dispatches
    /// button/menu shortcuts from the window root's PreviewKeyDown (supporting
    /// OEM punctuation keys and IME VK_PROCESSKEY that KeyboardAccelerator drops).
    void registerMenuShortcuts(xaml::FrameworkElement const &owner, int64_t view,
                               int32_t const *keys, int32_t const *modifiers,
                               int32_t const *items, int32_t count);
    /// The installed native routing entry for this exact control, or empty if none.
    std::string registeredButtonShortcut(controls::Primitives::ToggleButton const &button);
    bool dispatchWindowShortcut(controls::Grid const &windowRoot, int64_t windowNumber,
                                xaml::Input::KeyRoutedEventArgs const &args);

    /// Reads the control's theme again, so its template takes the resources written into the control.
    void readThemeAgain(xaml::FrameworkElement const &control);

    /// The words a label shows - the text block its border holds - or `element` itself where it is a text block;
    /// null for any other element.
    controls::TextBlock wordsOf(IInspectable const &element);

    /// The text block of the label `handle` names; throws for any other element.
    xaml::Media::ImageSource memoryPicture(uint8_t const *rgba, int32_t width, int32_t height);
    /// Install a memory image with native area filtering at the displayed DPI.
    void setMemoryPicture(controls::Image const &image, xaml::Media::ImageSource const &source);
    controls::RichTextBlock richWords(SwiftOmniUIObjectRef handle);
    void syncRichWords(SwiftOmniUIObjectRef handle);
    void followRichWordsLoaded(SwiftOmniUIObjectRef handle, controls::RichTextBlock const &rich);
    bool wordsUseSpacing(SwiftOmniUIObjectRef handle);
    void wordsUseSpacing(SwiftOmniUIObjectRef handle, bool usesSpacing);
    void wordsSetSpacingMetrics(SwiftOmniUIObjectRef handle, double baselineAdvance, double singleLineHeight);
    bool wordsSpacingMetrics(SwiftOmniUIObjectRef handle, double width, double &baselineAdvance,
                             double &singleLineHeight, bool &hasDecision, double &decidedLineHeight);
    void wordsRecordSpacingDecision(SwiftOmniUIObjectRef handle, double width, double lineHeight);
    void wordsClearSpacingDecision(SwiftOmniUIObjectRef handle);
    double wordsSingleLineHeight(SwiftOmniUIObjectRef handle);
    bool wordsHasExtras(SwiftOmniUIObjectRef handle);
    void wordsMarkExtras(SwiftOmniUIObjectRef handle, bool hasRich, bool hasHighlighters);
    /// Resolve additive line spacing using XAML's native measurements before
    /// the caller measures the label at its final constraint.
    bool measureWords(SwiftOmniUIObjectRef handle, winrt::Windows::Foundation::Size available);
    void invalidateWordsMeasurement(SwiftOmniUIObjectRef handle);
    controls::TextBlock labelWords(SwiftOmniUIObjectRef handle);

    /// Font values from the system's current text style, read through a reused
    /// native probe rather than making a throwaway TextBlock for every row.
    struct TextFontDefaults { double size; uint16_t weight; };
    TextFontDefaults textFontDefaults(int32_t textStyle);

    /// What assistive technology meets of an element: a label's words, or the element itself.
    xaml::UIElement metOf(IInspectable const &element);

    /// The first of the files `names` - UTF-8, each ended by a line feed - that the application's pictures hold;
    /// empty for none.
    std::wstring pictureFile(char const *names);

    /// A source drawing the application's picture `file` - a bitmap, or an SVG - at its own proportions.
    xaml::Media::ImageSource pictureSource(std::wstring const &file);

    controls::TextBlock buttonPictureCaption(controls::ContentControl const &button);
    std::string buttonPictureFact(controls::Primitives::ToggleButton const &button, std::string_view what);

    /// Gives an AppBar button its label and updates icon-only sizing and tooltip.
    bool setBarButtonCaption(controls::Control const &control, winrt::hstring const &words);

    /// Paints a panel clear while its view listens for the user or offers a context menu, so it is hit across its
    /// bounds and not only where its children stand; takes that away once neither holds. An author's background
    /// stays.
    void holdHitArea(xaml::UIElement const &element, int64_t view);
    bool hasPassiveHoverViews();

    /// WinUI's input scope the relay numbers `scope` (`WinUIInputScope`): the on-screen keyboard a field brings up.
    xaml::Input::InputScope inputScope(int32_t scope);

    /// Whether the window whose root is `root` presents sheets over its pages.
    bool showsSheets(controls::Grid const &root);

    /// Keeps what the screen reader was told, which a test reads back (`swiftomniui_winui_announced`).
    void announced(std::string const &words);

    /// Keeps what was handed to Windows to launch, which a test reads back (`swiftomniui_winui_launched`).
    void launched(std::string const &target);

    /// Ring-buffer layout event tracing, active only when `SWIFTOMNIUI_LAYOUT_TRACE=1`.
    extern bool layoutTraceEnabled;
    void traceLayoutEvent(char kind, int64_t id, double a, double b, double c, double d);
    void dumpLayoutTrace();

    struct PerfCounters {
        bool enabled = false;
        double panelMeasureMs = 0;
        double panelArrangeMs = 0;
        double displayPaintMs = 0;
        double displayPaintTiledMs = 0;
        double displayBeginEndMs = 0;
        double acrylicMs = 0;
        double layoutCommittedMs = 0;
        double tilePaintCount = 0;
    };
    extern PerfCounters perfCounters;
    inline double perfNowMs() {
        static double invFreq = [] {
            LARGE_INTEGER f{};
            QueryPerformanceFrequency(&f);
            return f.QuadPart > 0 ? 1000.0 / static_cast<double>(f.QuadPart) : 0.0;
        }();
        LARGE_INTEGER now{};
        QueryPerformanceCounter(&now);
        return static_cast<double>(now.QuadPart) * invFreq;
    }

    /// The file dialog showing in the process, and the field its file's name is typed in; null for none.
    HWND fileDialog();
    HWND fileNameField(HWND dialog);

    /// Says on standard error, where the host's log goes, what failed and why - the exception being handled,
    /// WinUI's, the standard library's or any other - so that none crosses the C boundary; answers its code, WinUI's
    /// own or `E_FAIL`. Called only inside a `catch (...)`.
    inline int32_t report(char const *where) {
        int32_t code = E_FAIL;
        std::string words;
        try {
            throw;
        } catch (winrt::hresult_error const &error) {
            code = error.code();
            words = winrt::to_string(error.message());
        } catch (std::exception const &error) {
            words = error.what();
        } catch (...) {
            words = "an exception of no kind known";
        }
        // As UTF-8: `%ls` stops at the first letter outside ASCII, the rest of the line with it.
        std::fprintf(stderr, "SwiftOmniUI WinUI: %s failed: 0x%08x %s\n", where, static_cast<unsigned>(code), words.c_str());
        std::fflush(stderr);
        return code;
    }

    /// A handler WinUI calls from its own loop, what it throws said and swallowed: one leaving it is stowed and ends
    /// the process.
    template <typename Handler>
    auto guarded(char const *where, Handler handler) {
        return [where, handler = std::move(handler)](auto &&...arguments) mutable {
            try {
                handler(std::forward<decltype(arguments)>(arguments)...);
            } catch (...) {
                report(where);
            }
        };
    }

    /// Hands a projected object's default interface to the host, AddRef'd.
    template <typename T>
    SwiftOmniUIObjectRef detach(T object) {
        return static_cast<SwiftOmniUIObjectRef>(winrt::detach_abi(object));
    }

    /// The object a handle holds, as the type it was made as: no QueryInterface.
    template <typename T>
    T borrow(SwiftOmniUIObjectRef handle) {
        T object{nullptr};
        winrt::copy_from_abi(object, handle);
        return object;
    }

    /// The object a handle holds, as any of its interfaces: one QueryInterface.
    template <typename T>
    T as(SwiftOmniUIObjectRef handle) {
        IInspectable object{nullptr};
        winrt::copy_from_abi(object, handle);
        return object.as<T>();
    }

    /// UTF-8 from the host as WinRT's string.
    inline winrt::hstring text(char const *utf8) {
        return winrt::to_hstring(std::string_view(utf8 ? utf8 : ""));
    }

    /// Cached immutable solid-colour brush on the UI thread, avoiding per-call COM activation.
    winrt::Microsoft::UI::Xaml::Media::SolidColorBrush solidBrush(uint32_t argb);

    /// Cached immutable FontFamily on the UI thread.
    winrt::Microsoft::UI::Xaml::Media::FontFamily cachedFontFamily(winrt::hstring const &name);

    /// A grid of rows, each given its height: `Auto` for one sized to what stands in it, a star for the rest.
    inline controls::Grid rows(std::initializer_list<bool> automatic) {
        controls::Grid grid;
        for (bool sized : automatic) {
            controls::RowDefinition row;
            row.Height(sized ? xaml::GridLengthHelper::Auto() : xaml::GridLengthHelper::FromValueAndType(1, xaml::GridUnitType::Star));
            grid.RowDefinitions().Append(row);
        }
        return grid;
    }

    /// The first element of type `T` in `element`'s tree, depth first, named `name` where one is given - a part of a
    /// control's template among them; null for none.
    template <typename T>
    T first(xaml::DependencyObject const &element, wchar_t const *name = nullptr) {
        auto count = xaml::Media::VisualTreeHelper::GetChildrenCount(element);
        for (int32_t index = 0; index < count; ++index) {
            auto child = xaml::Media::VisualTreeHelper::GetChild(element, index);
            auto found = child.try_as<T>();
            if (found && (!name || child.as<xaml::FrameworkElement>().Name() == name)) return found;
            if (auto inner = first<T>(child, name)) return inner;
        }
        return nullptr;
    }

    /// Whether `element` is a window decoration/layer, rather than one row's own content.
    inline bool isLayer(xaml::FrameworkElement const &element) {
        auto name = winrt::unbox_value_or<winrt::hstring>(element.Tag(), L"");
        return name == L"sheets" || name == L"overlay" || name == L"safeAreaBars"
            || name == L"chromeAcrylic" || name == L"columnAcrylic";
    }

    /// Stands `element` in `row` of `grid` in place of what stood there; returns whether the row changed.
    inline bool standInRow(controls::Grid const &grid, int32_t row, SwiftOmniUIObjectRef element) {
        auto children = grid.Children();
        auto next = element ? as<xaml::FrameworkElement>(element) : xaml::FrameworkElement{nullptr};
        bool changed = false;
        for (uint32_t index = children.Size(); index-- > 0;) {
            auto child = children.GetAt(index).as<xaml::FrameworkElement>();
            if (isLayer(child) || controls::Grid::GetRow(child) != row) continue;
            if (child == next) return changed;
            children.RemoveAt(index);
            changed = true;
        }
        if (!next) return changed;
        controls::Grid::SetRow(next, row);
        children.Append(next);
        return true;
    }
}
