// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

#include "DisplayLayer.h"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <mutex>
#include <thread>
#include <unordered_map>

#include <d2d1_3.h>
#include <d3d11.h>
#include <dwrite_1.h>
#include <shlwapi.h>
#include <wincodec.h>
#include <winrt/Microsoft.Graphics.DirectX.h>
#include <winrt/Microsoft.UI.Composition.h>
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Windows.Graphics.h>

using namespace swiftomniui;
namespace composition = winrt::Microsoft::UI::Composition;
namespace directx = winrt::Microsoft::Graphics::DirectX;
namespace hosting = winrt::Microsoft::UI::Xaml::Hosting;
namespace media = winrt::Microsoft::UI::Xaml::Media;

namespace {

// Exact Microsoft.UI.Composition COM interop interfaces (Microsoft.UI.Composition.Interop.h).
struct __declspec(uuid("2D6355C2-AD57-4EAE-92E4-4C3EFF65D578")) ICompDrawingSurfaceInterop : IUnknown {
    virtual HRESULT STDMETHODCALLTYPE BeginDraw(
        RECT const *updateRect, REFIID iid, void **updateObject, POINT *updateOffset) = 0;
    virtual HRESULT STDMETHODCALLTYPE EndDraw() = 0;
    virtual HRESULT STDMETHODCALLTYPE Resize(SIZE sizePixels) = 0;
    virtual HRESULT STDMETHODCALLTYPE Scroll(
        RECT const *scrollRect, RECT const *clipRect, int offsetX, int offsetY) = 0;
    virtual HRESULT STDMETHODCALLTYPE ResumeDraw() = 0;
    virtual HRESULT STDMETHODCALLTYPE SuspendDraw() = 0;
};

struct __declspec(uuid("4AFA8030-BC70-4B0C-B1C7-6E69F933DC83")) ICompGraphicsDeviceInterop : IUnknown {
    virtual HRESULT STDMETHODCALLTYPE GetRenderingDevice(IUnknown **value) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetRenderingDevice(IUnknown *value) = 0;
};

struct __declspec(uuid("FAB19398-6D19-4D8A-B752-8F096C396069")) ICompCompositorInterop : IUnknown {
    virtual HRESULT STDMETHODCALLTYPE CreateGraphicsDevice(IUnknown *renderingDevice, void **result) = 0;
};

enum class Op : int32_t {
    RoundedRect = 1,
    Ellipse = 2,
    Path = 3,
    Image = 4,
    Symbol = 5,
    Text = 6,
    PushClip = 7,
    PopClip = 8,
    PushOpacity = 9,
    PopOpacity = 10,
    PushTransform = 11,
    PopTransform = 12,
};

struct TextFormatKey {
    std::wstring family;
    uint32_t fontSizeBits;
    int32_t weight;
    int32_t alignment;
    bool italic;
    bool noWrap;
    bool centerParagraph;
    bool trimTail;

    bool operator==(TextFormatKey const &o) const {
        return fontSizeBits == o.fontSizeBits && weight == o.weight && alignment == o.alignment
            && italic == o.italic && noWrap == o.noWrap && centerParagraph == o.centerParagraph
            && trimTail == o.trimTail && family == o.family;
    }
};

struct TextFormatKeyHash {
    size_t operator()(TextFormatKey const &k) const {
        size_t h = std::hash<std::wstring>{}(k.family);
        h ^= static_cast<size_t>(k.fontSizeBits) + 0x9e3779b9 + (h << 6) + (h >> 2);
        h ^= static_cast<size_t>(k.weight) + 0x9e3779b9 + (h << 6) + (h >> 2);
        h ^= static_cast<size_t>((k.alignment << 4) | (k.trimTail ? 8 : 0) | (k.italic ? 4 : 0) | (k.noWrap ? 2 : 0) | (k.centerParagraph ? 1 : 0))
             + 0x9e3779b9 + (h << 6) + (h >> 2);
        return h;
    }
};

struct SvgEntry {
    winrt::com_ptr<ID2D1SvgDocument> doc;
    float width = 300.0f;
    float height = 150.0f;
};

struct SvgBitmapKey {
    std::wstring path;
    uint32_t width;
    uint32_t height;

    bool operator==(SvgBitmapKey const &o) const {
        return width == o.width && height == o.height && path == o.path;
    }
};

struct SvgBitmapKeyHash {
    size_t operator()(SvgBitmapKey const &k) const {
        size_t h = std::hash<std::wstring>{}(k.path);
        h ^= static_cast<size_t>(k.width) + 0x9e3779b9 + (h << 6) + (h >> 2);
        h ^= static_cast<size_t>(k.height) + 0x9e3779b9 + (h << 6) + (h >> 2);
        return h;
    }
};

struct MemoryBitmapData {
    int32_t width = 0;
    int32_t height = 0;
    std::vector<uint8_t> pbgra;
};

std::unordered_map<int64_t, MemoryBitmapData> &memoryBitmapStore() {
    static std::unordered_map<int64_t, MemoryBitmapData> store;
    return store;
}

int64_t nextMemoryBitmapID = 1;

bool endsWithSvg(std::wstring const &path) {
    if (path.size() < 4) return false;
    auto tail = path.substr(path.size() - 4);
    for (auto &ch : tail) ch = static_cast<wchar_t>(std::towlower(ch));
    return tail == L".svg";
}

size_t svgAttr(std::string const &tag, std::string const &name) {
    for (auto at = tag.find(name); at != std::string::npos; at = tag.find(name, at + 1)) {
        if (at == 0 || !std::isspace(static_cast<unsigned char>(tag[at - 1]))) continue;
        auto next = tag.find_first_not_of(" \t\r\n", at + name.size());
        if (next == std::string::npos || tag[next] != '=') continue;
        next = tag.find_first_not_of(" \t\r\n", next + 1);
        if (next != std::string::npos && (tag[next] == '"' || tag[next] == '\'')) return next + 1;
    }
    return std::string::npos;
}

double svgLength(std::string const &tag, std::string const &name) {
    auto at = svgAttr(tag, name);
    if (at == std::string::npos) return 0;
    char *end = nullptr;
    auto number = std::strtod(tag.c_str() + at, &end);
    std::string unit(end, std::strcspn(end, "\"' \t"));
    if (unit.empty() || unit == "px") return number;
    if (unit == "pt") return number * 96.0 / 72.0;
    if (unit == "pc") return number * 16.0;
    if (unit == "in") return number * 96.0;
    if (unit == "cm") return number * 96.0 / 2.54;
    if (unit == "mm") return number * 96.0 / 25.4;
    return 0;
}

void parseSvgDeclaredSize(std::string const &text, float &outW, float &outH) {
    outW = 300.0f;
    outH = 150.0f;
    auto start = text.find("<svg");
    if (start == std::string::npos) return;
    auto end = text.find('>', start);
    if (end == std::string::npos) return;
    auto tag = text.substr(start, end - start);
    double w = svgLength(tag, "width");
    double h = svgLength(tag, "height");
    double box[4] = {};
    if (auto at = svgAttr(tag, "viewBox"); at != std::string::npos) {
        char const *cursor = tag.c_str() + at;
        for (auto &n : box) {
            char *next = nullptr;
            n = std::strtod(cursor, &next);
            cursor = next + std::strspn(next, ", \t\r\n");
        }
    }
    if (box[2] > 0 && box[3] > 0) {
        if (w <= 0 && h <= 0) { w = box[2]; h = box[3]; }
        else if (w <= 0) { w = h * box[2] / box[3]; }
        else if (h <= 0) { h = w * box[3] / box[2]; }
    }
    if (w > 0 && h > 0) {
        outW = static_cast<float>(w);
        outH = static_cast<float>(h);
    }
}

struct GpuDevices {
    winrt::com_ptr<ID2D1Factory1> d2dFactory;
    winrt::com_ptr<IDWriteFactory> dwrite;
    winrt::com_ptr<IDWriteRenderingParams> renderingParams;
    winrt::com_ptr<IWICImagingFactory> wic;
    winrt::com_ptr<ID2D1Device> d2dDevice;
    winrt::com_ptr<ID2D1DeviceContext> cmdRecordDc;
    winrt::com_ptr<ID2D1DeviceContext5> svgDc;
    composition::Compositor compositor{nullptr};
    composition::CompositionGraphicsDevice compGraphics{nullptr};
    uint32_t compGraphicsGen = 0;
    std::wstring defaultFamily;
    wchar_t locale[LOCALE_NAME_MAX_LENGTH] = L"";
    uint32_t generation = 0;
    bool isWarp = false;

    composition::CompositionGraphicsDevice ensureCompGraphics(composition::Compositor const &c) {
        ensure();
        if (!c) return nullptr;
        if (!compGraphics || compositor != c) {
            auto interop = c.try_as<ICompCompositorInterop>();
            if (!interop) return nullptr;
            composition::CompositionGraphicsDevice created{nullptr};
            HRESULT hr = interop->CreateGraphicsDevice(d2dDevice.get(), winrt::put_abi(created));
            if (FAILED(hr) || !created) return nullptr;
            compositor = c;
            compGraphics = std::move(created);
            compGraphicsGen = generation;
            return compGraphics;
        }
        if (compGraphicsGen != generation) {
            if (auto gInterop = compGraphics.try_as<ICompGraphicsDeviceInterop>()) {
                HRESULT hr = gInterop->SetRenderingDevice(d2dDevice.get());
                if (SUCCEEDED(hr)) {
                    compGraphicsGen = generation;
                } else {
                    compGraphics = nullptr;
                    return ensureCompGraphics(c);
                }
            }
        }
        return compGraphics;
    }
    std::recursive_mutex cacheMutex;
    std::unordered_map<std::wstring, winrt::com_ptr<ID2D1Bitmap1>> bitmaps;
    std::unordered_map<std::wstring, SvgEntry> svgs;
    std::unordered_map<SvgBitmapKey, winrt::com_ptr<ID2D1Bitmap1>, SvgBitmapKeyHash> svgBitmaps;
    std::unordered_map<int64_t, winrt::com_ptr<ID2D1Bitmap1>> memBitmaps;
    std::unordered_map<TextFormatKey, winrt::com_ptr<IDWriteTextFormat>, TextFormatKeyHash> textFormats;

    void ensure() {
        if (!d2dFactory) {
            D2D1_FACTORY_OPTIONS opts{};
            winrt::check_hresult(D2D1CreateFactory(
                D2D1_FACTORY_TYPE_MULTI_THREADED, __uuidof(ID2D1Factory1), &opts, d2dFactory.put_void()));
            winrt::check_hresult(DWriteCreateFactory(
                DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory), reinterpret_cast<IUnknown **>(dwrite.put())));
            winrt::com_ptr<IDWriteRenderingParams> defaults;
            winrt::check_hresult(dwrite->CreateRenderingParams(defaults.put()));
            winrt::check_hresult(dwrite->CreateCustomRenderingParams(
                defaults->GetGamma(), defaults->GetEnhancedContrast(), defaults->GetClearTypeLevel(),
                DWRITE_PIXEL_GEOMETRY_FLAT, DWRITE_RENDERING_MODE_NATURAL_SYMMETRIC, renderingParams.put()));
            winrt::com_ptr<IDWriteFontCollection> fonts;
            UINT32 idx = 0;
            BOOL found = FALSE;
            if (SUCCEEDED(dwrite->GetSystemFontCollection(fonts.put()))) {
                fonts->FindFamilyName(L"Segoe UI Variable Text", &idx, &found);
            }
            defaultFamily = found ? L"Segoe UI Variable Text" : L"Segoe UI";
            GetUserDefaultLocaleName(locale, LOCALE_NAME_MAX_LENGTH);
            CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                             __uuidof(IWICImagingFactory), wic.put_void());
        }
        if (d2dDevice) return;
        winrt::com_ptr<ID3D11Device> d3d;
        auto createD3D = [&](D3D_DRIVER_TYPE driver) {
            d3d = nullptr;
            return D3D11CreateDevice(nullptr, driver, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                                     nullptr, 0, D3D11_SDK_VERSION, d3d.put(), nullptr, nullptr);
        };
        if (SUCCEEDED(createD3D(D3D_DRIVER_TYPE_HARDWARE))) {
            isWarp = false;
        } else {
            isWarp = true;
            winrt::check_hresult(createD3D(D3D_DRIVER_TYPE_WARP));
        }
        if (auto mt = d3d.try_as<ID3D10Multithread>()) {
            mt->SetMultithreadProtected(TRUE);
        }
        winrt::check_hresult(d2dFactory->CreateDevice(d3d.as<IDXGIDevice>().get(), d2dDevice.put()));
        cmdRecordDc = nullptr;
        svgDc = nullptr;
        bitmaps.clear();
        svgs.clear();
        svgBitmaps.clear();
        memBitmaps.clear();
        ++generation;
    }

    winrt::com_ptr<IDWriteTextFormat> makeTextFormat(std::wstring const &family, float fontSize, int32_t weight,
                                                     bool italic, int32_t alignment, bool noWrap, bool centerParagraph,
                                                     bool trimTail = true) {
        std::lock_guard<std::recursive_mutex> lock(cacheMutex);
        float clampedSize = std::max(1.0f, fontSize);
        int32_t clampedWeight = std::clamp(weight, 100, 950);
        uint32_t sizeBits = 0;
        std::memcpy(&sizeBits, &clampedSize, sizeof(sizeBits));
        bool applyTrimTail = noWrap && !centerParagraph && trimTail;
        TextFormatKey key{family.empty() ? defaultFamily : family, sizeBits, clampedWeight, alignment,
                          italic, noWrap, centerParagraph, applyTrimTail};
        if (auto it = textFormats.find(key); it != textFormats.end()) {
            return it->second;
        }
        winrt::com_ptr<IDWriteTextFormat> fmt;
        if (FAILED(dwrite->CreateTextFormat(
                key.family.c_str(), nullptr,
                static_cast<DWRITE_FONT_WEIGHT>(clampedWeight),
                italic ? DWRITE_FONT_STYLE_ITALIC : DWRITE_FONT_STYLE_NORMAL,
                DWRITE_FONT_STRETCH_NORMAL,
                clampedSize, locale, fmt.put()))) {
            return nullptr;
        }
        fmt->SetTextAlignment(
            alignment == 1 ? DWRITE_TEXT_ALIGNMENT_CENTER
            : alignment == 2 ? DWRITE_TEXT_ALIGNMENT_TRAILING
                             : DWRITE_TEXT_ALIGNMENT_LEADING);
        if (centerParagraph) fmt->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
        fmt->SetWordWrapping(noWrap ? DWRITE_WORD_WRAPPING_NO_WRAP : DWRITE_WORD_WRAPPING_WRAP);
        if (applyTrimTail) {
            winrt::com_ptr<IDWriteInlineObject> ellipsis;
            if (SUCCEEDED(dwrite->CreateEllipsisTrimmingSign(fmt.get(), ellipsis.put()))) {
                DWRITE_TRIMMING trimming{DWRITE_TRIMMING_GRANULARITY_CHARACTER, 0, 0};
                fmt->SetTrimming(&trimming, ellipsis.get());
            }
        }
        textFormats.emplace(std::move(key), fmt);
        return fmt;
    }

    ID2D1Bitmap1 *loadBitmap(ID2D1DeviceContext *dc, std::wstring const &path) {
        if (path.empty() || !wic) return nullptr;
        std::lock_guard<std::recursive_mutex> lock(cacheMutex);
        auto it = bitmaps.find(path);
        if (it != bitmaps.end()) return it->second.get();
        winrt::com_ptr<IWICBitmapDecoder> decoder;
        if (FAILED(wic->CreateDecoderFromFilename(path.c_str(), nullptr, GENERIC_READ,
                                                  WICDecodeMetadataCacheOnLoad, decoder.put()))) {
            return nullptr;
        }
        winrt::com_ptr<IWICBitmapFrameDecode> frame;
        if (FAILED(decoder->GetFrame(0, frame.put()))) return nullptr;
        winrt::com_ptr<IWICFormatConverter> converter;
        if (FAILED(wic->CreateFormatConverter(converter.put()))) return nullptr;
        if (FAILED(converter->Initialize(frame.get(), GUID_WICPixelFormat32bppPBGRA,
                                         WICBitmapDitherTypeNone, nullptr, 0.0, WICBitmapPaletteTypeCustom))) {
            return nullptr;
        }
        winrt::com_ptr<ID2D1Bitmap1> bmp;
        if (FAILED(dc->CreateBitmapFromWicBitmap(converter.get(), nullptr, bmp.put()))) return nullptr;
        if (bitmaps.size() >= 256) bitmaps.clear();
        auto *raw = bmp.get();
        bitmaps.emplace(path, std::move(bmp));
        return raw;
    }

    ID2D1Bitmap1 *loadMemoryBitmap(ID2D1DeviceContext *dc, int64_t id) {
        std::lock_guard<std::recursive_mutex> lock(cacheMutex);
        if (auto it = memBitmaps.find(id); it != memBitmaps.end()) return it->second.get();
        auto &store = memoryBitmapStore();
        auto found = store.find(id);
        if (found == store.end()) return nullptr;
        auto const &data = found->second;
        if (data.width <= 0 || data.height <= 0 || data.pbgra.empty()) return nullptr;
        D2D1_BITMAP_PROPERTIES1 props = D2D1::BitmapProperties1(
            D2D1_BITMAP_OPTIONS_NONE,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
            96.0f, 96.0f);
        winrt::com_ptr<ID2D1Bitmap1> bmp;
        if (FAILED(dc->CreateBitmap(D2D1::SizeU(static_cast<UINT32>(data.width), static_cast<UINT32>(data.height)),
                                    data.pbgra.data(), static_cast<UINT32>(data.width) * 4, &props, bmp.put()))) {
            return nullptr;
        }
        auto *raw = bmp.get();
        memBitmaps.emplace(id, std::move(bmp));
        return raw;
    }

    ID2D1DeviceContext5 *ensureSvgDc() {
        std::lock_guard<std::recursive_mutex> lock(cacheMutex);
        if (svgDc) return svgDc.get();
        if (!d2dDevice) return nullptr;
        winrt::com_ptr<ID2D1DeviceContext> baseDc;
        if (FAILED(d2dDevice->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, baseDc.put())) || !baseDc) {
            return nullptr;
        }
        baseDc->QueryInterface(__uuidof(ID2D1DeviceContext5), svgDc.put_void());
        return svgDc.get();
    }

    SvgEntry *loadSvg(std::wstring const &path) {
        if (path.empty()) return nullptr;
        std::lock_guard<std::recursive_mutex> lock(cacheMutex);
        if (auto it = svgs.find(path); it != svgs.end()) return &it->second;
        auto *dc5 = ensureSvgDc();
        if (!dc5) return nullptr;
        FILE *file = nullptr;
        if (_wfopen_s(&file, path.c_str(), L"rb") != 0 || !file) return nullptr;
        std::string text;
        char buffer[16384];
        for (size_t read; (read = std::fread(buffer, 1, sizeof(buffer), file)) > 0;) text.append(buffer, read);
        std::fclose(file);
        if (text.empty()) return nullptr;
        float w = 300.0f, h = 150.0f;
        parseSvgDeclaredSize(text, w, h);
        winrt::com_ptr<IStream> stream;
        stream.attach(SHCreateMemStream(reinterpret_cast<BYTE const *>(text.data()),
                                        static_cast<UINT>(text.size())));
        if (!stream) return nullptr;
        winrt::com_ptr<ID2D1SvgDocument> doc;
        if (FAILED(dc5->CreateSvgDocument(stream.get(), D2D1::SizeF(w, h), doc.put())) || !doc) return nullptr;
        if (svgs.size() >= 256) svgs.clear();
        auto [it, _] = svgs.emplace(path, SvgEntry{std::move(doc), w, h});
        return &it->second;
    }

    ID2D1Bitmap1 *rasterizeSvg(std::wstring const &path, uint32_t pxW, uint32_t pxH) {
        std::lock_guard<std::recursive_mutex> lock(cacheMutex);
        pxW = std::clamp(pxW, 1u, 1024u);
        pxH = std::clamp(pxH, 1u, 1024u);
        SvgBitmapKey key{path, pxW, pxH};
        if (auto it = svgBitmaps.find(key); it != svgBitmaps.end()) return it->second.get();
        auto *svg = loadSvg(path);
        auto *dc5 = ensureSvgDc();
        if (!svg || !svg->doc || !dc5 || svg->width <= 0 || svg->height <= 0) return nullptr;
        D2D1_BITMAP_PROPERTIES1 props = D2D1::BitmapProperties1(
            D2D1_BITMAP_OPTIONS_TARGET,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
            96.0f, 96.0f);
        winrt::com_ptr<ID2D1Bitmap1> target;
        if (FAILED(dc5->CreateBitmap(D2D1::SizeU(pxW, pxH), nullptr, 0, &props, target.put())) || !target) {
            return nullptr;
        }
        dc5->SetTarget(target.get());
        dc5->SetTransform(D2D1::Matrix3x2F::Scale(static_cast<float>(pxW) / svg->width,
                                                 static_cast<float>(pxH) / svg->height));
        dc5->BeginDraw();
        dc5->Clear(D2D1::ColorF(0, 0, 0, 0));
        dc5->DrawSvgDocument(svg->doc.get());
        HRESULT hr = dc5->EndDraw();
        dc5->SetTarget(nullptr);
        if (FAILED(hr)) return nullptr;
        if (svgBitmaps.size() >= 512) svgBitmaps.clear();
        auto *raw = target.get();
        svgBitmaps.emplace(std::move(key), std::move(target));
        return raw;
    }
};

GpuDevices &gpu() {
    static GpuDevices instance;
    return instance;
}

D2D1_COLOR_F argbToColorF(uint32_t argb, float opacity = 1.0f) {
    float a = ((argb >> 24) & 0xFF) / 255.0f * opacity;
    float r = ((argb >> 16) & 0xFF) / 255.0f;
    float g = ((argb >> 8) & 0xFF) / 255.0f;
    float b = (argb & 0xFF) / 255.0f;
    return D2D1::ColorF(r, g, b, a);
}

struct GpuInlineObject : winrt::implements<GpuInlineObject, IDWriteInlineObject> {
    float width = 0.0f;
    float height = 0.0f;
    float baseline = 0.0f;

    GpuInlineObject(float w, float h, float b) : width(w), height(h), baseline(b) {}

    HRESULT STDMETHODCALLTYPE Draw(void *, IDWriteTextRenderer *, FLOAT, FLOAT, BOOL, BOOL, IUnknown *) noexcept override {
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE GetMetrics(DWRITE_INLINE_OBJECT_METRICS *metrics) noexcept override {
        if (!metrics) return E_POINTER;
        metrics->width = width;
        metrics->height = height;
        metrics->baseline = baseline;
        metrics->supportsSideways = FALSE;
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE GetOverhangMetrics(DWRITE_OVERHANG_METRICS *overhangs) noexcept override {
        if (!overhangs) return E_POINTER;
        *overhangs = {0.0f, 0.0f, 0.0f, 0.0f};
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE GetBreakConditions(DWRITE_BREAK_CONDITION *before, DWRITE_BREAK_CONDITION *after) noexcept override {
        if (before) *before = DWRITE_BREAK_CONDITION_CAN_BREAK;
        if (after) *after = DWRITE_BREAK_CONDITION_CAN_BREAK;
        return S_OK;
    }
};

enum class InlineDrawKind : uint8_t {
    Image = 1,
    Symbol = 2,
    ShiftedText = 3,
};

struct InlineDrawItem {
    uint32_t textPos = 0;
    InlineDrawKind kind = InlineDrawKind::Image;
    std::wstring payload;
    float relX = 0.0f;
    float relY = 0.0f;
    float width = 0.0f;
    float height = 0.0f;
    float baselineOffset = 0.0f;
    float fontSize = 14.0f;
    int32_t weight = 400;
    uint32_t color = 0;
    bool hasColor = false;
    winrt::com_ptr<IDWriteTextLayout> subLayout;
};

struct BgHighlightRect {
    D2D1_RECT_F rect{};
    uint32_t argb = 0;
};

struct ColoredRangeSpec {
    DWRITE_TEXT_RANGE range{};
    uint32_t argb = 0;
};

struct CachedRunSpec {
    std::wstring text;
    int32_t flags = 0;
    uint32_t color = 0;
    uint32_t bg = 0;
    uint32_t sizeBits = 0;
    int32_t weight = 0;
    bool italic = false;
    std::wstring family;
    uint32_t baselineBits = 0;
    std::wstring inlinePayload;
    uint32_t inlineWBits = 0;
    uint32_t inlineHBits = 0;

    bool operator==(CachedRunSpec const &o) const {
        return flags == o.flags && color == o.color && bg == o.bg
            && sizeBits == o.sizeBits && weight == o.weight && italic == o.italic
            && baselineBits == o.baselineBits && inlineWBits == o.inlineWBits && inlineHBits == o.inlineHBits
            && text == o.text && family == o.family && inlinePayload == o.inlinePayload;
    }
};

struct TextLayoutKey {
    std::wstring defaultFamily;
    uint32_t defaultFontSizeBits = 0;
    int32_t defaultWeight = 400;
    int32_t alignment = 0;
    int32_t vAlign = 0;
    int32_t truncation = 0;
    int32_t lineLimit = 0;
    uint32_t lineSpacingBits = 0;
    uint32_t lineHeightBits = 0;
    uint32_t charSpacingBits = 0;
    uint32_t maxWBits = 0;
    uint32_t maxHBits = 0;
    bool defaultItalic = false;
    std::vector<CachedRunSpec> runs;

    bool operator==(TextLayoutKey const &o) const {
        return defaultFontSizeBits == o.defaultFontSizeBits
            && defaultWeight == o.defaultWeight
            && alignment == o.alignment
            && vAlign == o.vAlign
            && truncation == o.truncation
            && lineLimit == o.lineLimit
            && lineSpacingBits == o.lineSpacingBits
            && lineHeightBits == o.lineHeightBits
            && charSpacingBits == o.charSpacingBits
            && maxWBits == o.maxWBits
            && maxHBits == o.maxHBits
            && defaultItalic == o.defaultItalic
            && defaultFamily == o.defaultFamily
            && runs == o.runs;
    }
};

uint32_t floatBitsNormalized(float v) {
    if (v == 0.0f) v = 0.0f;
    uint32_t b = 0;
    std::memcpy(&b, &v, sizeof(b));
    return b;
}

float bitsToFloat(uint32_t b) {
    float v = 0.0f;
    std::memcpy(&v, &b, sizeof(v));
    return v;
}

struct TextLayoutKeyHash {
    size_t operator()(TextLayoutKey const &k) const {
        size_t h = std::hash<std::wstring>{}(k.defaultFamily);
        auto mix = [&](size_t v) { h ^= v + 0x9e3779b9 + (h << 6) + (h >> 2); };
        mix(k.defaultFontSizeBits);
        mix(static_cast<size_t>(k.defaultWeight));
        mix(static_cast<size_t>((k.truncation << 12) | (k.alignment << 8) | (k.vAlign << 4) | (k.defaultItalic ? 1 : 0)));
        mix(static_cast<size_t>(k.lineLimit));
        mix(k.lineSpacingBits);
        mix(k.lineHeightBits);
        mix(k.charSpacingBits);
        mix(k.maxWBits);
        mix(k.maxHBits);
        mix(k.runs.size());
        for (auto const &r : k.runs) {
            mix(std::hash<std::wstring>{}(r.text));
            mix(static_cast<size_t>(r.flags));
            if (r.flags != 0) {
                mix(r.color);
                mix(r.bg);
                mix(r.sizeBits);
                mix(static_cast<size_t>(r.weight));
                mix(r.baselineBits);
                if (!r.family.empty()) mix(std::hash<std::wstring>{}(r.family));
                if (!r.inlinePayload.empty()) {
                    mix(std::hash<std::wstring>{}(r.inlinePayload));
                    mix(r.inlineWBits);
                    mix(r.inlineHBits);
                }
            }
        }
        return h;
    }
};

struct CachedTextLayoutEntry {
    std::mutex drawMutex;
    winrt::com_ptr<IDWriteTextLayout> layout;
    uint32_t utf16Length = 0;
    uint32_t lineCount = 0;
    uint32_t explicitBreaks = 0;
    double measuredW = 0.0;
    double measuredH = 0.0;
    float origMaxW = 0.0f;
    float layoutWidth = 0.0f;
    float layoutHeight = 0.0f;
    float naturalSingleLineHeight = 0.0f;
    float naturalBaseline = 0.0f;
    float appliedLineSpacing = 0.0f;
    std::vector<DWRITE_LINE_METRICS> lines;
    std::vector<BgHighlightRect> bgRects;
    std::vector<ColoredRangeSpec> coloredRanges;
    std::vector<InlineDrawItem> inlineDraws;
    uint64_t ownColorHash = 0;
    uint64_t appliedColorHash = 0;
    uint32_t appliedBrushOpacityQuant = UINT32_MAX;
    uint32_t brushDeviceGen = 0;
    bool isTrimmed = false;
    bool hasPotentialColorGlyphs = false;
};

struct CachedHeadMiddleBase {
    std::wstring fullText;
    struct SpanRecord {
        uint32_t start = 0;
        uint32_t length = 0;
        size_t runIndex = 0;
    };
    std::vector<SpanRecord> spans;
    std::vector<DWRITE_CLUSTER_METRICS> clusters;
    std::vector<uint32_t> clusterStarts;
    float untruncatedWidth = 0.0f;
    float ellipsisWidth = 0.0f;
    std::shared_ptr<CachedTextLayoutEntry> untruncatedEntry;
    uint32_t lastKeepPrefixEnd = UINT32_MAX;
    uint32_t lastKeepSuffixStart = UINT32_MAX;
    std::shared_ptr<CachedTextLayoutEntry> lastTruncEntry;
};

struct TextLayoutCacheStore {
    uint32_t deviceGen = 0;
    std::unordered_map<uint64_t, winrt::com_ptr<ID2D1SolidColorBrush>> sharedBrushes;
    std::unordered_map<TextLayoutKey, std::shared_ptr<CachedTextLayoutEntry>, TextLayoutKeyHash> entries;
    // Single-line leading-aligned layouts are invariant for any maxW >= measuredW,
    // so an unconstrained/wide measure immediately hits on Arrange/paint regardless of slot width.
    std::unordered_map<TextLayoutKey, std::shared_ptr<CachedTextLayoutEntry>, TextLayoutKeyHash> singleLineLeading;
    // Reusable shaped layouts keyed by content (maxWBits = 0, maxHBits = 0). On width changes
    // (e.g. sidebar/window resize), DirectWrite's SetMaxWidth re-wraps without re-shaping glyphs.
    std::unordered_map<TextLayoutKey, std::shared_ptr<CachedTextLayoutEntry>, TextLayoutKeyHash> shapedLayouts;
    std::unordered_map<TextLayoutKey, std::shared_ptr<CachedHeadMiddleBase>, TextLayoutKeyHash> headMiddleBases;
    std::unordered_map<size_t, float> ellipsisWidths;

    void syncGeneration(uint32_t gen) {
        if (deviceGen != gen) {
            sharedBrushes.clear();
            entries.clear();
            singleLineLeading.clear();
            shapedLayouts.clear();
            headMiddleBases.clear();
            ellipsisWidths.clear();
            deviceGen = gen;
        }
    }

    ID2D1SolidColorBrush *getBrush(ID2D1DeviceContext *dc, uint32_t gen, uint32_t argb, float opacity) {
        syncGeneration(gen);
        uint64_t key = (static_cast<uint64_t>(argb) << 16)
                     | static_cast<uint64_t>(std::clamp(static_cast<int>(opacity * 65535.0f + 0.5f), 0, 65535));
        if (auto it = sharedBrushes.find(key); it != sharedBrushes.end()) {
            return it->second.get();
        }
        if (sharedBrushes.size() >= 1024) sharedBrushes.clear();
        winrt::com_ptr<ID2D1SolidColorBrush> b;
        if (FAILED(dc->CreateSolidColorBrush(argbToColorF(argb, opacity), b.put()))) return nullptr;
        auto *raw = b.get();
        sharedBrushes.emplace(key, std::move(b));
        return raw;
    }
};

TextLayoutCacheStore &layoutCacheStore() {
    static TextLayoutCacheStore store;
    return store;
}

bool isColorOnlyShapingRuns(std::vector<CachedRunSpec> const &runs) {
    if (runs.empty()) return false;
    for (auto const &r : runs) {
        if ((r.flags & ~1) != 0) return false;
    }
    return runs.size() > 1 || (runs[0].flags & 1) != 0;
}

TextLayoutKey makeNormalizedShapingKey(TextLayoutKey const &key) {
    TextLayoutKey out = key;
    out.maxWBits = 0;
    out.maxHBits = 0;
    if (isColorOnlyShapingRuns(key.runs)) {
        std::wstring combined;
        size_t totalLen = 0;
        for (auto const &r : key.runs) totalLen += r.text.size();
        combined.reserve(totalLen);
        for (auto const &r : key.runs) combined += r.text;
        out.runs.clear();
        CachedRunSpec plain;
        plain.text = std::move(combined);
        out.runs.push_back(std::move(plain));
    }
    return out;
}

uint64_t hashColoredRanges(std::vector<ColoredRangeSpec> const &ranges) {
    if (ranges.empty()) return 0;
    uint64_t h = 14695981039346656037ull;
    auto mix = [&](uint64_t v) {
        h ^= v;
        h *= 1099511628211ull;
    };
    for (auto const &cr : ranges) {
        mix(cr.range.startPosition);
        mix(cr.range.length);
        mix(cr.argb);
    }
    return h == 0 ? 1 : h;
}

std::shared_ptr<CachedTextLayoutEntry> getOrCreateTextLayout(GpuDevices &dev, TextLayoutKey const &rawKey) {
    // Phase 1: Fast cache lookup under cacheMutex (released before heavy DirectWrite shaping
    // so TextShapeWorkerPool threads shape uncached layouts in true parallel across CPU cores).
    auto &store = layoutCacheStore();
    TextLayoutKey key = rawKey;
    float maxW = 1.0f;
    float maxH = 1.0f;
    bool isSymbol = false;
    bool isSingleLine = false;
    bool customHeadOrMiddle = false;
    bool useShapedCache = false;
    bool colorOnlyNormalized = false;

    std::unique_lock<std::recursive_mutex> lock(dev.cacheMutex);
    store.syncGeneration(dev.generation);

    if (key.defaultFamily.empty()) key.defaultFamily = dev.defaultFamily;
    // Top-aligned (vAlign == 0) line layout and glyph positions are independent of maxH.
    if (key.vAlign == 0) key.maxHBits = floatBitsNormalized(1000000.0f);

    if (auto it = store.entries.find(key); it != store.entries.end()) {
        return it->second;
    }

    maxW = std::max(1.0f, bitsToFloat(key.maxWBits));
    maxH = std::max(1.0f, bitsToFloat(key.maxHBits));
    isSymbol = (key.lineLimit == -2);
    isSingleLine = (key.lineLimit == 1 || isSymbol);
    customHeadOrMiddle = (key.lineLimit == 1 && !isSymbol && (key.truncation == 1 || key.truncation == 2) && maxW < 999999.0f);
    useShapedCache = !isSymbol && !customHeadOrMiddle && key.vAlign == 0;
    colorOnlyNormalized = useShapedCache && isColorOnlyShapingRuns(key.runs);

    if (useShapedCache) {
        TextLayoutKey contentKey = makeNormalizedShapingKey(key);
        if (auto it = store.shapedLayouts.find(contentKey); it != store.shapedLayouts.end()) {
            auto &cand = it->second;
            if (cand && cand->layout) {
                bool sameWidth = std::abs(cand->origMaxW - maxW) <= 0.01f;
                bool sameBreaksFit = !cand->isTrimmed && key.alignment == 0
                    && cand->layoutWidth <= maxW
                    && (cand->lineCount <= 1 + cand->explicitBreaks || maxW <= cand->origMaxW);
                if (sameWidth || sameBreaksFit) {
                    return cand;
                }
                float candLineHeight = bitsToFloat(key.lineHeightBits);
                float candLineSpacing = bitsToFloat(key.lineSpacingBits);
                if (SUCCEEDED(cand->layout->SetMaxWidth(maxW))) {
                    if (key.vAlign != 0) cand->layout->SetMaxHeight(maxH);
                    DWRITE_TEXT_METRICS m{};
                    if (SUCCEEDED(cand->layout->GetMetrics(&m))) {
                        bool metricsOk = true;
                        if (candLineHeight <= 0.0f && candLineSpacing > 0.0f) {
                            bool needsUniform = m.lineCount > 1;
                            bool hasUniform = cand->appliedLineSpacing > 0.0f;
                            if (needsUniform != hasUniform) {
                                if (needsUniform) {
                                    float single = cand->naturalSingleLineHeight > 0.0f
                                        ? cand->naturalSingleLineHeight
                                        : (m.height / static_cast<float>(m.lineCount));
                                    float baseline = cand->naturalBaseline > 0.0f
                                        ? cand->naturalBaseline
                                        : (single * 0.8f);
                                    float advance = single + candLineSpacing;
                                    cand->layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, advance, baseline);
                                    cand->appliedLineSpacing = candLineSpacing;
                                } else {
                                    cand->layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_DEFAULT, 0.0f, 0.0f);
                                    cand->appliedLineSpacing = 0.0f;
                                }
                                metricsOk = SUCCEEDED(cand->layout->GetMetrics(&m));
                            }
                        }
                        if (metricsOk) {
                            float trailingGap = (cand->appliedLineSpacing > 0.0f && m.lineCount > 1)
                                ? cand->appliedLineSpacing : 0.0f;
                            float effectiveH = std::max(0.0f, m.height - trailingGap);
                            cand->layoutWidth = m.widthIncludingTrailingWhitespace;
                            cand->layoutHeight = effectiveH;
                            cand->lineCount = m.lineCount;
                            double mw = std::ceil(m.widthIncludingTrailingWhitespace);
                            double mh = std::ceil(effectiveH);
                            bool needLines = (key.lineLimit > 0 || isSingleLine);
                            cand->lines.clear();
                            bool trimmed = false;
                            if (needLines) {
                                UINT32 lc = 0;
                                cand->layout->GetLineMetrics(nullptr, 0, &lc);
                                if (lc > 0) {
                                    cand->lines.resize(lc);
                                    if (FAILED(cand->layout->GetLineMetrics(cand->lines.data(), lc, &lc))) {
                                        cand->lines.clear();
                                    } else {
                                        cand->lines.resize(lc);
                                    }
                                }
                                if (key.lineLimit > 0 && static_cast<int32_t>(cand->lines.size()) > key.lineLimit) {
                                    double hSum = 0.0;
                                    for (int32_t i = 0; i < key.lineLimit; ++i) hSum += cand->lines[static_cast<size_t>(i)].height;
                                    if (cand->appliedLineSpacing > 0.0f) {
                                        hSum = std::max(0.0, hSum - static_cast<double>(cand->appliedLineSpacing));
                                    }
                                    mh = std::ceil(hSum);
                                }
                                for (auto const &ln : cand->lines) {
                                    if (ln.isTrimmed) { trimmed = true; break; }
                                }
                            }
                            cand->measuredW = mw;
                            cand->measuredH = mh;
                            cand->origMaxW = maxW;
                            cand->isTrimmed = trimmed;
                            return cand;
                        }
                    }
                }
            }
        }
    }

    if (customHeadOrMiddle) {
        TextLayoutKey contentKey = key;
        contentKey.maxWBits = 0;
        contentKey.maxHBits = 0;
        if (auto bit = store.headMiddleBases.find(contentKey); bit != store.headMiddleBases.end() && bit->second) {
            auto &base = *bit->second;
            if (base.untruncatedWidth <= maxW + 0.5f) {
                if (base.untruncatedEntry) {
                    return base.untruncatedEntry;
                }
            } else if (!base.clusters.empty()) {
                float budget = std::max(0.0f, maxW - base.ellipsisWidth);
                UINT32 clusterCount = static_cast<UINT32>(base.clusters.size());
                uint32_t keepPrefixEnd = 0;
                uint32_t keepSuffixStart = static_cast<uint32_t>(base.fullText.size());
                if (key.truncation == 1) {
                    float used = 0.0f;
                    UINT32 c = clusterCount;
                    while (c > 0) {
                        float cw = base.clusters[c - 1].width;
                        if (used + cw > budget) break;
                        used += cw;
                        --c;
                    }
                    keepSuffixStart = base.clusterStarts[c];
                } else {
                    float used = 0.0f;
                    UINT32 lo = 0;
                    UINT32 hi = clusterCount;
                    bool takeLeft = true;
                    while (lo < hi) {
                        float wLeft = base.clusters[lo].width;
                        float wRight = base.clusters[hi - 1].width;
                        if (takeLeft) {
                            if (used + wLeft <= budget) { used += wLeft; ++lo; takeLeft = false; continue; }
                            if (used + wRight <= budget) { used += wRight; --hi; continue; }
                            break;
                        } else {
                            if (used + wRight <= budget) { used += wRight; --hi; takeLeft = true; continue; }
                            if (used + wLeft <= budget) { used += wLeft; ++lo; continue; }
                            break;
                        }
                    }
                    keepPrefixEnd = base.clusterStarts[lo];
                    keepSuffixStart = base.clusterStarts[hi];
                }
                if (keepPrefixEnd == base.lastKeepPrefixEnd && keepSuffixStart == base.lastKeepSuffixStart && base.lastTruncEntry) {
                    return base.lastTruncEntry;
                }
                float defaultFontSize = std::max(1.0f, bitsToFloat(key.defaultFontSizeBits));
                auto fmt = dev.makeTextFormat(key.defaultFamily, defaultFontSize, key.defaultWeight,
                                              key.defaultItalic, key.alignment, true, false, false);
                if (fmt) {
                    std::wstring truncText;
                    truncText.reserve(keepPrefixEnd + 1 + (base.fullText.size() - keepSuffixStart));
                    if (keepPrefixEnd > 0) truncText.append(base.fullText, 0, keepPrefixEnd);
                    truncText.push_back(L'\u2026');
                    if (keepSuffixStart < base.fullText.size()) {
                        truncText.append(base.fullText, keepSuffixStart, base.fullText.size() - keepSuffixStart);
                    }
                    winrt::com_ptr<IDWriteTextLayout> truncLayout;
                    if (SUCCEEDED(dev.dwrite->CreateTextLayout(
                            truncText.c_str(), static_cast<UINT32>(truncText.size()), fmt.get(), maxW, maxH, truncLayout.put()))) {
                        if (key.vAlign == 1) truncLayout->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
                        else if (key.vAlign == 2) truncLayout->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_FAR);
                        float characterSpacing = bitsToFloat(key.charSpacingBits);
                        if (characterSpacing != 0.0f) {
                            if (auto layout1 = truncLayout.try_as<IDWriteTextLayout1>()) {
                                layout1->SetCharacterSpacing(0.0f, characterSpacing, 0.0f,
                                                             DWRITE_TEXT_RANGE{0, static_cast<UINT32>(truncText.size())});
                            }
                        }
                        auto truncEntry = std::make_shared<CachedTextLayoutEntry>();
                        auto applyMappedSpan = [&](CachedHeadMiddleBase::SpanRecord const &span, uint32_t newStart, uint32_t newLen) {
                            if (newLen == 0) return;
                            auto const &spec = key.runs[span.runIndex];
                            DWRITE_TEXT_RANGE r{newStart, newLen};
                            float runSize = (spec.flags & 4) != 0 ? std::max(1.0f, bitsToFloat(spec.sizeBits)) : defaultFontSize;
                            int32_t runWeight = (spec.flags & 8) != 0 ? std::clamp(spec.weight, 100, 950) : key.defaultWeight;
                            bool runItalic = (spec.flags & 16) != 0 ? spec.italic : key.defaultItalic;
                            std::wstring const &runFamily = ((spec.flags & 32) != 0 && !spec.family.empty()) ? spec.family : key.defaultFamily;
                            if ((spec.flags & 4) != 0) truncLayout->SetFontSize(runSize, r);
                            if ((spec.flags & 8) != 0) truncLayout->SetFontWeight(static_cast<DWRITE_FONT_WEIGHT>(runWeight), r);
                            if ((spec.flags & 16) != 0) truncLayout->SetFontStyle(runItalic ? DWRITE_FONT_STYLE_ITALIC : DWRITE_FONT_STYLE_NORMAL, r);
                            if ((spec.flags & 32) != 0 && !spec.family.empty()) truncLayout->SetFontFamilyName(runFamily.c_str(), r);
                            if ((spec.flags & 64) != 0) truncLayout->SetUnderline(TRUE, r);
                            if ((spec.flags & 128) != 0) truncLayout->SetStrikethrough(TRUE, r);
                            if ((spec.flags & 1) != 0) truncEntry->coloredRanges.push_back(ColoredRangeSpec{r, spec.color});
                        };
                        for (auto const &span : base.spans) {
                            uint32_t s0 = span.start;
                            uint32_t s1 = span.start + span.length;
                            if (s0 < keepPrefixEnd) {
                                uint32_t p1 = std::min(s1, keepPrefixEnd);
                                applyMappedSpan(span, s0, p1 - s0);
                            }
                            if (s1 > keepSuffixStart) {
                                uint32_t q0 = std::max(s0, keepSuffixStart);
                                uint32_t dst = keepPrefixEnd + 1 + (q0 - keepSuffixStart);
                                applyMappedSpan(span, dst, s1 - q0);
                            }
                        }
                        float lineHeight = bitsToFloat(key.lineHeightBits);
                        if (lineHeight > 0.0f) {
                            truncLayout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, lineHeight, lineHeight * 0.8f);
                        }
                        DWRITE_TEXT_METRICS tm{};
                        if (SUCCEEDED(truncLayout->GetMetrics(&tm))) {
                            truncEntry->utf16Length = static_cast<uint32_t>(truncText.size());
                            truncEntry->lineCount = tm.lineCount;
                            truncEntry->layoutWidth = tm.widthIncludingTrailingWhitespace;
                            truncEntry->layoutHeight = tm.height;
                            truncEntry->measuredW = std::ceil(tm.widthIncludingTrailingWhitespace);
                            truncEntry->measuredH = std::ceil(tm.height);
                            truncEntry->origMaxW = maxW;
                            truncEntry->isTrimmed = true;
                            truncEntry->ownColorHash = hashColoredRanges(truncEntry->coloredRanges);
                            UINT32 lc = 0;
                            truncLayout->GetLineMetrics(nullptr, 0, &lc);
                            if (lc > 0) {
                                truncEntry->lines.resize(lc);
                                if (FAILED(truncLayout->GetLineMetrics(truncEntry->lines.data(), lc, &lc))) {
                                    truncEntry->lines.clear();
                                } else {
                                    truncEntry->lines.resize(lc);
                                }
                            }
                            truncEntry->layout = std::move(truncLayout);
                            base.lastKeepPrefixEnd = keepPrefixEnd;
                            base.lastKeepSuffixStart = keepSuffixStart;
                            base.lastTruncEntry = truncEntry;
                            return truncEntry;
                        }
                    }
                }
            }
        }
    }

    if (key.alignment == 0) {
        TextLayoutKey slKey = key;
        slKey.maxWBits = 0;
        if (auto it = store.singleLineLeading.find(slKey); it != store.singleLineLeading.end()) {
            auto const &cand = it->second;
            if (cand->lineCount <= 1 + cand->explicitBreaks) {
                if (cand->layoutWidth <= maxW) {
                    return cand;
                }
            } else if (cand->layoutWidth <= maxW && maxW <= cand->origMaxW) {
                return cand;
            }
        }
    }

    // Phase 2: Release cacheMutex before CPU-heavy DirectWrite shaping (CreateTextLayout,
    // run styling, GetMetrics, GetLineMetrics, HitTestTextRange). DWRITE_FACTORY_TYPE_SHARED
    // is thread-safe so TextShapeWorkerPool workers shape multiple layouts concurrently.
    lock.unlock();

    float defaultFontSize = std::max(1.0f, bitsToFloat(key.defaultFontSizeBits));
    bool trimTail = isSingleLine && !isSymbol && key.truncation == 0;
    auto fmt = dev.makeTextFormat(key.defaultFamily, defaultFontSize, key.defaultWeight,
                                  key.defaultItalic, key.alignment, isSingleLine, isSymbol, trimTail);
    if (!fmt) return nullptr;

    std::wstring fullText;
    size_t estimatedChars = 0;
    for (auto const &r : key.runs) estimatedChars += r.text.size() + 1;
    fullText.reserve(estimatedChars);

    struct SpanRecord {
        uint32_t start = 0;
        uint32_t length = 0;
        size_t runIndex = 0;
    };
    std::vector<SpanRecord> spans;
    spans.reserve(key.runs.size());
    for (size_t idx = 0; idx < key.runs.size(); ++idx) {
        auto const &r = key.runs[idx];
        uint32_t start = static_cast<uint32_t>(fullText.size());
        if ((r.flags & (512 | 1024)) != 0 && r.text.empty()) {
            fullText.push_back(L'\uFFFC');
        } else {
            fullText += r.text;
        }
        uint32_t len = static_cast<uint32_t>(fullText.size()) - start;
        spans.push_back(SpanRecord{start, len, idx});
    }
    if (fullText.empty()) return nullptr;

    winrt::com_ptr<IDWriteTextLayout> layout;
    if (FAILED(dev.dwrite->CreateTextLayout(
            fullText.c_str(), static_cast<UINT32>(fullText.size()), fmt.get(), maxW, maxH, layout.put()))) {
        return nullptr;
    }
    if (key.vAlign == 1) layout->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
    else if (key.vAlign == 2) layout->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_FAR);

    float characterSpacing = bitsToFloat(key.charSpacingBits);
    if (characterSpacing != 0.0f) {
        if (auto layout1 = layout.try_as<IDWriteTextLayout1>()) {
            layout1->SetCharacterSpacing(0.0f, characterSpacing, 0.0f,
                                         DWRITE_TEXT_RANGE{0, static_cast<UINT32>(fullText.size())});
        }
    }

    auto entry = std::make_shared<CachedTextLayoutEntry>();
    entry->utf16Length = static_cast<uint32_t>(fullText.size());
    {
        uint32_t explicitBreaks = 0;
        for (size_t i = 0; i < fullText.size(); ++i) {
            wchar_t ch = fullText[i];
            if (ch == L'\n' || ch == L'\u2028' || ch == L'\u2029' || ch == L'\x0B' || ch == L'\x0C') {
                ++explicitBreaks;
            } else if (ch == L'\r') {
                ++explicitBreaks;
                if (i + 1 < fullText.size() && fullText[i + 1] == L'\n') ++i;
            }
        }
        entry->explicitBreaks = explicitBreaks;
    }

    for (auto const &span : spans) {
        if (span.length == 0) continue;
        auto const &spec = key.runs[span.runIndex];
        DWRITE_TEXT_RANGE range{span.start, span.length};
        float runSize = (spec.flags & 4) != 0 ? std::max(1.0f, bitsToFloat(spec.sizeBits)) : defaultFontSize;
        int32_t runWeight = (spec.flags & 8) != 0 ? std::clamp(spec.weight, 100, 950) : key.defaultWeight;
        bool runItalic = (spec.flags & 16) != 0 ? spec.italic : key.defaultItalic;
        std::wstring const &runFamily = ((spec.flags & 32) != 0 && !spec.family.empty()) ? spec.family : key.defaultFamily;
        float baselineOffset = (spec.flags & 256) != 0 ? bitsToFloat(spec.baselineBits) : 0.0f;

        if ((spec.flags & 512) != 0) {
            float iw = std::max(0.0f, bitsToFloat(spec.inlineWBits));
            float ih = std::max(0.0f, bitsToFloat(spec.inlineHBits));
            auto inlineObj = winrt::make<GpuInlineObject>(iw, ih, ih + baselineOffset);
            layout->SetInlineObject(inlineObj.get(), range);
            InlineDrawItem item;
            item.textPos = span.start;
            item.kind = InlineDrawKind::Image;
            item.payload = spec.inlinePayload;
            item.width = iw;
            item.height = ih;
            item.baselineOffset = baselineOffset;
            item.hasColor = (spec.flags & 1) != 0;
            item.color = spec.color;
            entry->inlineDraws.push_back(std::move(item));
        } else if ((spec.flags & 1024) != 0) {
            float iw = std::max(1.0f, bitsToFloat(spec.inlineWBits));
            float ih = std::max(1.0f, bitsToFloat(spec.inlineHBits));
            auto inlineObj = winrt::make<GpuInlineObject>(iw, ih, ih + baselineOffset);
            layout->SetInlineObject(inlineObj.get(), range);
            InlineDrawItem item;
            item.textPos = span.start;
            item.kind = InlineDrawKind::Symbol;
            item.payload = spec.inlinePayload;
            item.width = iw;
            item.height = ih;
            item.baselineOffset = baselineOffset;
            item.fontSize = (spec.flags & 4) != 0 ? runSize : std::min(iw, ih);
            item.weight = runWeight;
            item.hasColor = (spec.flags & 1) != 0;
            item.color = spec.color;
            entry->inlineDraws.push_back(std::move(item));
        } else if ((spec.flags & 256) != 0 && baselineOffset != 0.0f) {
            auto subFmt = dev.makeTextFormat(runFamily, runSize, runWeight, runItalic, 0, true, false);
            winrt::com_ptr<IDWriteTextLayout> subLayout;
            if (subFmt && SUCCEEDED(dev.dwrite->CreateTextLayout(
                    spec.text.c_str(), static_cast<UINT32>(spec.text.size()),
                    subFmt.get(), 1000000.0f, 1000000.0f, subLayout.put()))) {
                DWRITE_TEXT_RANGE subRange{0, static_cast<UINT32>(spec.text.size())};
                if ((spec.flags & 64) != 0) subLayout->SetUnderline(TRUE, subRange);
                if ((spec.flags & 128) != 0) subLayout->SetStrikethrough(TRUE, subRange);
                if (characterSpacing != 0.0f) {
                    if (auto sub1 = subLayout.try_as<IDWriteTextLayout1>()) {
                        sub1->SetCharacterSpacing(0.0f, characterSpacing, 0.0f, subRange);
                    }
                }
                DWRITE_TEXT_METRICS subM{};
                subLayout->GetMetrics(&subM);
                UINT32 subLinesCount = 0;
                subLayout->GetLineMetrics(nullptr, 0, &subLinesCount);
                float subBase = subM.height * 0.8f;
                if (subLinesCount > 0) {
                    std::vector<DWRITE_LINE_METRICS> subLines(subLinesCount);
                    if (SUCCEEDED(subLayout->GetLineMetrics(subLines.data(), subLinesCount, &subLinesCount))) {
                        subBase = subLines[0].baseline;
                    }
                }
                auto inlineObj = winrt::make<GpuInlineObject>(
                    subM.widthIncludingTrailingWhitespace, subM.height, subBase + baselineOffset);
                layout->SetInlineObject(inlineObj.get(), range);
                InlineDrawItem item;
                item.textPos = span.start;
                item.kind = InlineDrawKind::ShiftedText;
                item.width = subM.widthIncludingTrailingWhitespace;
                item.height = subM.height;
                item.baselineOffset = subBase + baselineOffset - subM.height;
                item.hasColor = (spec.flags & 1) != 0;
                item.color = spec.color;
                item.subLayout = std::move(subLayout);
                entry->inlineDraws.push_back(std::move(item));
            }
        } else {
            if ((spec.flags & 4) != 0) layout->SetFontSize(runSize, range);
            if ((spec.flags & 8) != 0) layout->SetFontWeight(static_cast<DWRITE_FONT_WEIGHT>(runWeight), range);
            if ((spec.flags & 16) != 0) layout->SetFontStyle(runItalic ? DWRITE_FONT_STYLE_ITALIC : DWRITE_FONT_STYLE_NORMAL, range);
            if ((spec.flags & 32) != 0 && !spec.family.empty()) layout->SetFontFamilyName(spec.family.c_str(), range);
            if ((spec.flags & 64) != 0) layout->SetUnderline(TRUE, range);
            if ((spec.flags & 128) != 0) layout->SetStrikethrough(TRUE, range);
            if ((spec.flags & 1) != 0) {
                entry->coloredRanges.push_back(ColoredRangeSpec{range, spec.color});
            }
        }
    }

    float lineHeight = bitsToFloat(key.lineHeightBits);
    float lineSpacing = bitsToFloat(key.lineSpacingBits);
    DWRITE_TEXT_METRICS metrics{};
    bool haveMetrics = false;
    if (lineHeight > 0.0f) {
        layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, lineHeight, lineHeight * 0.8f);
    } else if (lineSpacing > 0.0f) {
        if (SUCCEEDED(layout->GetMetrics(&metrics))) {
            haveMetrics = true;
            if (metrics.lineCount > 0) {
                entry->naturalSingleLineHeight = metrics.height / static_cast<float>(metrics.lineCount);
                UINT32 naturalLc = 0;
                layout->GetLineMetrics(nullptr, 0, &naturalLc);
                if (naturalLc > 0) {
                    std::vector<DWRITE_LINE_METRICS> naturalLines(naturalLc);
                    if (SUCCEEDED(layout->GetLineMetrics(naturalLines.data(), naturalLc, &naturalLc)) && naturalLc > 0) {
                        entry->naturalBaseline = naturalLines[0].baseline;
                    }
                }
                if (entry->naturalBaseline <= 0.0f) {
                    entry->naturalBaseline = entry->naturalSingleLineHeight * 0.8f;
                }
            }
            if (metrics.lineCount > 1) {
                float advance = entry->naturalSingleLineHeight + lineSpacing;
                layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, advance, entry->naturalBaseline);
                entry->appliedLineSpacing = lineSpacing;
                haveMetrics = false;
            }
        }
    }

    if (!haveMetrics && FAILED(layout->GetMetrics(&metrics))) return nullptr;

    // Character/cluster-level head or middle truncation for single-line GPU text,
    // matching macOS/SwiftUI `.truncationMode(.head | .middle)` semantics.
    bool wasCustomTruncated = false;
    std::shared_ptr<CachedHeadMiddleBase> newHeadMiddleBase;
    uint32_t newKeepPrefixEnd = UINT32_MAX;
    uint32_t newKeepSuffixStart = UINT32_MAX;
    if (customHeadOrMiddle && entry->inlineDraws.empty()) {
        UINT32 clusterCount = 0;
        layout->GetClusterMetrics(nullptr, 0, &clusterCount);
        if (clusterCount > 0) {
            std::vector<DWRITE_CLUSTER_METRICS> clusters(clusterCount);
            if (SUCCEEDED(layout->GetClusterMetrics(clusters.data(), clusterCount, &clusterCount)) && clusterCount > 0) {
                clusters.resize(clusterCount);
                float ellipsisW = defaultFontSize * 0.8f;
                size_t ellHash = std::hash<std::wstring>{}(key.defaultFamily);
                auto mixEll = [&](size_t v) { ellHash ^= v + 0x9e3779b9 + (ellHash << 6) + (ellHash >> 2); };
                mixEll(key.defaultFontSizeBits);
                mixEll(static_cast<size_t>(key.defaultWeight));
                mixEll(static_cast<size_t>(key.defaultItalic ? 1 : 0));
                bool foundEll = false;
                {
                    std::lock_guard<std::recursive_mutex> ellLock(dev.cacheMutex);
                    if (auto eit = store.ellipsisWidths.find(ellHash); eit != store.ellipsisWidths.end()) {
                        ellipsisW = eit->second;
                        foundEll = true;
                    }
                }
                if (!foundEll) {
                    winrt::com_ptr<IDWriteTextLayout> ellLayout;
                    if (SUCCEEDED(dev.dwrite->CreateTextLayout(L"\u2026", 1, fmt.get(), 1000000.0f, maxH, ellLayout.put()))) {
                        DWRITE_TEXT_METRICS em{};
                        if (SUCCEEDED(ellLayout->GetMetrics(&em))) ellipsisW = em.widthIncludingTrailingWhitespace;
                    }
                    std::lock_guard<std::recursive_mutex> ellLock(dev.cacheMutex);
                    if (store.ellipsisWidths.size() >= 256) store.ellipsisWidths.clear();
                    store.ellipsisWidths.emplace(ellHash, ellipsisW);
                }
                std::vector<uint32_t> clusterStarts(clusterCount + 1, 0);
                for (UINT32 c = 0; c < clusterCount; ++c) {
                    clusterStarts[c + 1] = clusterStarts[c] + clusters[c].length;
                }
                newHeadMiddleBase = std::make_shared<CachedHeadMiddleBase>();
                newHeadMiddleBase->fullText = fullText;
                newHeadMiddleBase->spans.reserve(spans.size());
                for (auto const &sp : spans) {
                    newHeadMiddleBase->spans.push_back(CachedHeadMiddleBase::SpanRecord{sp.start, sp.length, sp.runIndex});
                }
                newHeadMiddleBase->clusters = clusters;
                newHeadMiddleBase->clusterStarts = clusterStarts;
                newHeadMiddleBase->untruncatedWidth = metrics.widthIncludingTrailingWhitespace;
                newHeadMiddleBase->ellipsisWidth = ellipsisW;

                if (metrics.widthIncludingTrailingWhitespace > maxW + 0.5f) {
                    float budget = std::max(0.0f, maxW - ellipsisW);
                    uint32_t keepPrefixEnd = 0;
                    uint32_t keepSuffixStart = static_cast<uint32_t>(fullText.size());
                    if (key.truncation == 1) {
                        // Head truncation: "…" + longest trailing clusters that fit.
                        float used = 0.0f;
                        UINT32 c = clusterCount;
                        while (c > 0) {
                            float cw = clusters[c - 1].width;
                            if (used + cw > budget) break;
                            used += cw;
                            --c;
                        }
                        keepSuffixStart = clusterStarts[c];
                    } else {
                        // Middle truncation: balance leading + trailing clusters around "…".
                        float used = 0.0f;
                        UINT32 lo = 0;
                        UINT32 hi = clusterCount;
                        bool takeLeft = true;
                        while (lo < hi) {
                            float wLeft = clusters[lo].width;
                            float wRight = clusters[hi - 1].width;
                            if (takeLeft) {
                                if (used + wLeft <= budget) { used += wLeft; ++lo; takeLeft = false; continue; }
                                if (used + wRight <= budget) { used += wRight; --hi; continue; }
                                break;
                            } else {
                                if (used + wRight <= budget) { used += wRight; --hi; takeLeft = true; continue; }
                                if (used + wLeft <= budget) { used += wLeft; ++lo; continue; }
                                break;
                            }
                        }
                        keepPrefixEnd = clusterStarts[lo];
                        keepSuffixStart = clusterStarts[hi];
                    }

                    std::wstring truncText;
                    truncText.reserve(keepPrefixEnd + 1 + (fullText.size() - keepSuffixStart));
                    if (keepPrefixEnd > 0) truncText.append(fullText, 0, keepPrefixEnd);
                    truncText.push_back(L'\u2026');
                    if (keepSuffixStart < fullText.size()) truncText.append(fullText, keepSuffixStart, fullText.size() - keepSuffixStart);

                    winrt::com_ptr<IDWriteTextLayout> truncLayout;
                    if (SUCCEEDED(dev.dwrite->CreateTextLayout(
                            truncText.c_str(), static_cast<UINT32>(truncText.size()), fmt.get(), maxW, maxH, truncLayout.put()))) {
                        if (key.vAlign == 1) truncLayout->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
                        else if (key.vAlign == 2) truncLayout->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_FAR);
                        if (characterSpacing != 0.0f) {
                            if (auto layout1 = truncLayout.try_as<IDWriteTextLayout1>()) {
                                layout1->SetCharacterSpacing(0.0f, characterSpacing, 0.0f,
                                                             DWRITE_TEXT_RANGE{0, static_cast<UINT32>(truncText.size())});
                            }
                        }
                        entry->coloredRanges.clear();
                        entry->bgRects.clear();
                        auto applyMappedSpan = [&](SpanRecord const &span, uint32_t newStart, uint32_t newLen) {
                            if (newLen == 0) return;
                            auto const &spec = key.runs[span.runIndex];
                            DWRITE_TEXT_RANGE r{newStart, newLen};
                            float runSize = (spec.flags & 4) != 0 ? std::max(1.0f, bitsToFloat(spec.sizeBits)) : defaultFontSize;
                            int32_t runWeight = (spec.flags & 8) != 0 ? std::clamp(spec.weight, 100, 950) : key.defaultWeight;
                            bool runItalic = (spec.flags & 16) != 0 ? spec.italic : key.defaultItalic;
                            std::wstring const &runFamily = ((spec.flags & 32) != 0 && !spec.family.empty()) ? spec.family : key.defaultFamily;
                            if ((spec.flags & 4) != 0) truncLayout->SetFontSize(runSize, r);
                            if ((spec.flags & 8) != 0) truncLayout->SetFontWeight(static_cast<DWRITE_FONT_WEIGHT>(runWeight), r);
                            if ((spec.flags & 16) != 0) truncLayout->SetFontStyle(runItalic ? DWRITE_FONT_STYLE_ITALIC : DWRITE_FONT_STYLE_NORMAL, r);
                            if ((spec.flags & 32) != 0 && !spec.family.empty()) truncLayout->SetFontFamilyName(runFamily.c_str(), r);
                            if ((spec.flags & 64) != 0) truncLayout->SetUnderline(TRUE, r);
                            if ((spec.flags & 128) != 0) truncLayout->SetStrikethrough(TRUE, r);
                            if ((spec.flags & 1) != 0) entry->coloredRanges.push_back(ColoredRangeSpec{r, spec.color});
                        };
                        for (auto const &span : spans) {
                            uint32_t s0 = span.start;
                            uint32_t s1 = span.start + span.length;
                            if (s0 < keepPrefixEnd) {
                                uint32_t p1 = std::min(s1, keepPrefixEnd);
                                applyMappedSpan(span, s0, p1 - s0);
                            }
                            if (s1 > keepSuffixStart) {
                                uint32_t q0 = std::max(s0, keepSuffixStart);
                                uint32_t dst = keepPrefixEnd + 1 + (q0 - keepSuffixStart);
                                applyMappedSpan(span, dst, s1 - q0);
                            }
                        }
                        if (lineHeight > 0.0f) {
                            truncLayout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, lineHeight, lineHeight * 0.8f);
                        }
                        if (SUCCEEDED(truncLayout->GetMetrics(&metrics))) {
                            layout = std::move(truncLayout);
                            entry->utf16Length = static_cast<uint32_t>(truncText.size());
                            wasCustomTruncated = true;
                            newKeepPrefixEnd = keepPrefixEnd;
                            newKeepSuffixStart = keepSuffixStart;
                        }
                    }
                }
            }
        }
    }

    float trailingGap = (entry->appliedLineSpacing > 0.0f && metrics.lineCount > 1)
        ? entry->appliedLineSpacing : 0.0f;
    float effectiveHeight = std::max(0.0f, metrics.height - trailingGap);
    entry->layoutWidth = metrics.widthIncludingTrailingWhitespace;
    entry->layoutHeight = effectiveHeight;
    entry->lineCount = metrics.lineCount;
    double measuredW = std::ceil(metrics.widthIncludingTrailingWhitespace);
    double measuredH = std::ceil(effectiveHeight);

    bool needEagerLines = (key.lineLimit > 0 || isSingleLine || !entry->inlineDraws.empty());
    if (needEagerLines) {
        UINT32 lineCount = 0;
        layout->GetLineMetrics(nullptr, 0, &lineCount);
        if (lineCount > 0) {
            entry->lines.resize(lineCount);
            if (FAILED(layout->GetLineMetrics(entry->lines.data(), lineCount, &lineCount))) {
                entry->lines.clear();
            } else {
                entry->lines.resize(lineCount);
            }
        }
    }

    if (key.lineLimit > 0 && static_cast<int32_t>(entry->lines.size()) > key.lineLimit) {
        double hSum = 0.0;
        for (int32_t i = 0; i < key.lineLimit; ++i) {
            hSum += entry->lines[static_cast<size_t>(i)].height;
        }
        if (entry->appliedLineSpacing > 0.0f) {
            hSum = std::max(0.0, hSum - static_cast<double>(entry->appliedLineSpacing));
        }
        measuredH = std::ceil(hSum);
    }
    entry->measuredW = measuredW;
    entry->measuredH = measuredH;
    entry->origMaxW = maxW;

    // Precompute background highlight rects in layout-relative coordinates.
    for (auto const &span : spans) {
        if (span.length == 0) continue;
        auto const &spec = key.runs[span.runIndex];
        if ((spec.flags & 2) == 0) continue;
        UINT32 hitCount = 0;
        layout->HitTestTextRange(span.start, span.length, 0.0f, 0.0f, nullptr, 0, &hitCount);
        if (hitCount > 0) {
            std::vector<DWRITE_HIT_TEST_METRICS> hits(hitCount);
            if (SUCCEEDED(layout->HitTestTextRange(span.start, span.length, 0.0f, 0.0f, hits.data(), hitCount, &hitCount))) {
                for (UINT32 h = 0; h < hitCount; ++h) {
                    float bgH = (entry->appliedLineSpacing > 0.0f && hits[h].height > entry->appliedLineSpacing + 1.0f)
                        ? (hits[h].height - entry->appliedLineSpacing) : hits[h].height;
                    entry->bgRects.push_back(BgHighlightRect{
                        D2D1::RectF(hits[h].left, hits[h].top, hits[h].left + hits[h].width, hits[h].top + bgH),
                        spec.bg});
                }
            }
        }
    }

    // Precompute layout-relative (relX, relY) for every inline image/symbol/shifted run.
    if (!entry->inlineDraws.empty()) {
        for (auto &item : entry->inlineDraws) {
            float hx = 0.0f, hy = 0.0f;
            DWRITE_HIT_TEST_METRICS hm{};
            if (SUCCEEDED(layout->HitTestTextPosition(item.textPos, FALSE, &hx, &hy, &hm))) {
                item.relX = hm.left;
                float lineTop = hm.top;
                float lineBaseline = hm.height * 0.8f;
                uint32_t posCursor = 0;
                float yCursor = 0.0f;
                for (auto const &ln : entry->lines) {
                    if (item.textPos >= posCursor && item.textPos < posCursor + ln.length) {
                        lineTop = yCursor;
                        lineBaseline = ln.baseline;
                        break;
                    }
                    posCursor += ln.length;
                    yCursor += ln.height;
                }
                item.relY = (lineTop + lineBaseline) - (item.height + item.baselineOffset);
            }
        }
    }

    entry->layout = std::move(layout);
    bool potentialColor = false;
    for (wchar_t ch : fullText) {
        if (ch >= 0xD800 || (ch >= 0x2600 && ch <= 0x27BF) || ch == 0x200D || ch == 0xFE0F) {
            potentialColor = true;
            break;
        }
    }
    entry->hasPotentialColorGlyphs = potentialColor;

    bool isTrimmed = wasCustomTruncated;
    for (auto const &ln : entry->lines) {
        if (ln.isTrimmed) { isTrimmed = true; break; }
    }
    entry->isTrimmed = isTrimmed;

    if (colorOnlyNormalized) {
        entry->coloredRanges.clear();
    }
    entry->ownColorHash = hashColoredRanges(entry->coloredRanges);

    // Phase 3: Re-acquire cacheMutex briefly solely to publish the shaped entry.
    lock.lock();
    store.syncGeneration(dev.generation);

    if (newHeadMiddleBase && entry->bgRects.empty()) {
        TextLayoutKey contentKey = key;
        contentKey.maxWBits = 0;
        contentKey.maxHBits = 0;
        if (auto existing = store.headMiddleBases.find(contentKey); existing != store.headMiddleBases.end() && existing->second) {
            if (wasCustomTruncated) {
                existing->second->lastKeepPrefixEnd = newKeepPrefixEnd;
                existing->second->lastKeepSuffixStart = newKeepSuffixStart;
                existing->second->lastTruncEntry = entry;
            } else {
                existing->second->untruncatedEntry = entry;
            }
            return entry;
        }
        if (wasCustomTruncated) {
            newHeadMiddleBase->lastKeepPrefixEnd = newKeepPrefixEnd;
            newHeadMiddleBase->lastKeepSuffixStart = newKeepSuffixStart;
            newHeadMiddleBase->lastTruncEntry = entry;
        } else {
            newHeadMiddleBase->untruncatedEntry = entry;
        }
        if (store.headMiddleBases.size() >= 1024) {
            store.headMiddleBases.clear();
        }
        store.headMiddleBases.insert_or_assign(std::move(contentKey), std::move(newHeadMiddleBase));
        return entry;
    }

    if (useShapedCache && entry->inlineDraws.empty() && entry->bgRects.empty()) {
        if (store.shapedLayouts.size() >= 2048) {
            store.shapedLayouts.clear();
        }
        store.shapedLayouts.insert_or_assign(makeNormalizedShapingKey(key), entry);
        return entry;
    }

    if (store.entries.size() >= 4096) {
        store.entries.clear();
        store.singleLineLeading.clear();
    }
    store.entries.emplace(key, entry);

    // Alias-cache at the tight measured width for leading-aligned UNTRIMMED labels so an
    // unconstrained/wide measure immediately hits on Arrange & selection reads, without
    // ever poisoning the cache with a width-dependent trimmed layout.
    if (!isTrimmed && key.alignment == 0 && measuredW > 0.0 && static_cast<float>(measuredW) < maxW) {
        TextLayoutKey tightKey = key;
        tightKey.maxWBits = floatBitsNormalized(static_cast<float>(measuredW));
        store.entries.try_emplace(std::move(tightKey), entry);
    }
    if (!isTrimmed && key.alignment == 0 && measuredW > 0.0
        && measuredW <= static_cast<double>(maxW) + 0.5) {
        TextLayoutKey slKey = key;
        slKey.maxWBits = 0;
        if (entry->lineCount <= 1 + entry->explicitBreaks) {
            store.singleLineLeading.insert_or_assign(std::move(slKey), entry);
        } else {
            store.singleLineLeading.try_emplace(std::move(slKey), entry);
        }
    }
    return entry;
}

struct SolidBrushPool {
    ID2D1DeviceContext *dc;

    struct LocalKey {
        ID2D1DeviceContext *dc;
        uint32_t gen;
        uint64_t colorOp;
        bool operator==(LocalKey const &o) const {
            return dc == o.dc && gen == o.gen && colorOp == o.colorOp;
        }
    };
    struct LocalKeyHash {
        size_t operator()(LocalKey const &k) const {
            size_t h = std::hash<void *>{}(k.dc);
            h ^= std::hash<uint32_t>{}(k.gen) + 0x9e3779b9 + (h << 6) + (h >> 2);
            h ^= std::hash<uint64_t>{}(k.colorOp) + 0x9e3779b9 + (h << 6) + (h >> 2);
            return h;
        }
    };

    ID2D1SolidColorBrush *get(uint32_t argb, float opacity) {
        thread_local uint32_t tlsGen = 0;
        thread_local std::unordered_map<LocalKey, winrt::com_ptr<ID2D1SolidColorBrush>, LocalKeyHash> tlsBrushes;
        uint32_t curGen = gpu().generation;
        if (tlsGen != curGen) {
            tlsBrushes.clear();
            tlsGen = curGen;
        }
        uint64_t colorOp = (static_cast<uint64_t>(argb) << 16)
                         | static_cast<uint64_t>(std::clamp(static_cast<int>(opacity * 65535.0f + 0.5f), 0, 65535));
        LocalKey key{dc, curGen, colorOp};
        if (auto it = tlsBrushes.find(key); it != tlsBrushes.end()) {
            return it->second.get();
        }
        if (tlsBrushes.size() >= 512) tlsBrushes.clear();
        winrt::com_ptr<ID2D1SolidColorBrush> b;
        if (FAILED(dc->CreateSolidColorBrush(argbToColorF(argb, opacity), b.put()))) return nullptr;
        auto *raw = b.get();
        tlsBrushes.emplace(key, std::move(b));
        return raw;
    }
};

struct CmdReader {
    EncodedDisplayCommands const &cmd;
    SolidBrushPool *brushPool = nullptr;
    size_t i = 0;
    size_t d = 0;
    bool ok = true;

    bool more() const { return ok && i < cmd.ints.size(); }

    int32_t nextInt() {
        if (i >= cmd.ints.size()) { ok = false; return 0; }
        return cmd.ints[i++];
    }

    double nextDouble() {
        if (d >= cmd.doubles.size()) { ok = false; return 0.0; }
        return cmd.doubles[d++];
    }

    std::wstring const &stringAt(int32_t idx) const {
        static const std::wstring empty;
        if (idx < 0 || static_cast<size_t>(idx) >= cmd.strings.size()) return empty;
        return cmd.strings[static_cast<size_t>(idx)];
    }

    D2D1_RECT_F nextRect() {
        float x = static_cast<float>(nextDouble());
        float y = static_cast<float>(nextDouble());
        float w = static_cast<float>(nextDouble());
        float h = static_cast<float>(nextDouble());
        return D2D1::RectF(x, y, x + std::max(0.0f, w), y + std::max(0.0f, h));
    }

    winrt::com_ptr<ID2D1Brush> nextBrush(ID2D1DeviceContext *dc, D2D1_RECT_F const &bounds, float opacity, bool isDark = false) {
        int32_t kind = nextInt();
        if (!ok || kind == 0) return nullptr;
        if (kind == 1) {
            uint32_t argb = static_cast<uint32_t>(nextInt());
            if (argb == 0x01000001u) argb = isDark ? 0x15FFFFFFu : 0x0F000000u;
            if (!ok || opacity <= 0 || ((argb >> 24) & 0xFF) == 0) return nullptr;
            if (brushPool) {
                if (auto *raw = brushPool->get(argb, opacity)) {
                    winrt::com_ptr<ID2D1Brush> ref;
                    ref.copy_from(raw);
                    return ref;
                }
                return nullptr;
            }
            winrt::com_ptr<ID2D1SolidColorBrush> solid;
            if (SUCCEEDED(dc->CreateSolidColorBrush(argbToColorF(argb, opacity), solid.put()))) {
                return solid;
            }
            return nullptr;
        }
        if (kind == 2 || kind == 3) {
            int32_t count = nextInt();
            float g0 = static_cast<float>(nextDouble());
            float g1 = static_cast<float>(nextDouble());
            float g2 = static_cast<float>(nextDouble());
            float g3 = static_cast<float>(nextDouble());
            std::vector<D2D1_GRADIENT_STOP> stops;
            stops.reserve(std::max<int32_t>(0, count));
            for (int32_t k = 0; k < count; ++k) {
                uint32_t argb = static_cast<uint32_t>(nextInt());
                float offset = static_cast<float>(nextDouble());
                stops.push_back(D2D1::GradientStop(offset, argbToColorF(argb, opacity)));
            }
            if (!ok || opacity <= 0 || stops.empty()) return nullptr;
            winrt::com_ptr<ID2D1GradientStopCollection> collection;
            if (FAILED(dc->CreateGradientStopCollection(stops.data(), static_cast<UINT32>(stops.size()), collection.put()))) {
                return nullptr;
            }
            float w = bounds.right - bounds.left;
            float h = bounds.bottom - bounds.top;
            if (kind == 2) {
                winrt::com_ptr<ID2D1LinearGradientBrush> linear;
                auto props = D2D1::LinearGradientBrushProperties(
                    D2D1::Point2F(bounds.left + g0 * w, bounds.top + g1 * h),
                    D2D1::Point2F(bounds.left + g2 * w, bounds.top + g3 * h));
                if (SUCCEEDED(dc->CreateLinearGradientBrush(props, collection.get(), linear.put()))) {
                    return linear;
                }
            } else {
                winrt::com_ptr<ID2D1RadialGradientBrush> radial;
                auto props = D2D1::RadialGradientBrushProperties(
                    D2D1::Point2F(bounds.left + g0 * w, bounds.top + g1 * h),
                    D2D1::Point2F(0, 0),
                    std::max(0.001f, g2 * w),
                    std::max(0.001f, g3 * h));
                if (SUCCEEDED(dc->CreateRadialGradientBrush(props, collection.get(), radial.put()))) {
                    return radial;
                }
            }
        }
        return nullptr;
    }
};

bool parseOpTextPayload(CmdReader &r, GpuDevices &dev, D2D1_RECT_F &outRect,
                        uint32_t &outDefaultColor, float &outOpacity, TextLayoutKey &outKey) {
    int32_t runCount = r.nextInt();
    int32_t rawAlign = r.nextInt();
    outKey.alignment = rawAlign & 0xF;
    outKey.vAlign = (rawAlign >> 4) & 0xF;
    outKey.truncation = (rawAlign >> 8) & 0xF;
    outKey.lineLimit = r.nextInt();
    outDefaultColor = static_cast<uint32_t>(r.nextInt());
    outKey.defaultWeight = r.nextInt();
    outKey.defaultItalic = r.nextInt() != 0;
    int32_t familyIdx = r.nextInt();
    outKey.defaultFamily = r.stringAt(familyIdx);
    if (outKey.defaultFamily.empty()) outKey.defaultFamily = dev.defaultFamily;
    outRect = r.nextRect();
    outKey.lineSpacingBits = floatBitsNormalized(static_cast<float>(r.nextDouble()));
    outKey.lineHeightBits = floatBitsNormalized(static_cast<float>(r.nextDouble()));
    outKey.charSpacingBits = floatBitsNormalized(static_cast<float>(r.nextDouble()));
    outKey.defaultFontSizeBits = floatBitsNormalized(static_cast<float>(r.nextDouble()));
    outOpacity = static_cast<float>(r.nextDouble());
    outKey.maxWBits = floatBitsNormalized(std::max(1.0f, outRect.right - outRect.left));
    outKey.maxHBits = floatBitsNormalized(std::max(1.0f, outRect.bottom - outRect.top));

    outKey.runs.clear();
    outKey.runs.reserve(std::max<int32_t>(0, runCount));
    bool anyContent = false;
    for (int32_t k = 0; k < runCount; ++k) {
        int32_t txtIdx = r.nextInt();
        int32_t flags = r.nextInt();
        CachedRunSpec spec;
        spec.text = r.stringAt(txtIdx);
        spec.flags = flags;
        if (!spec.text.empty() || (flags & (512 | 1024)) != 0) anyContent = true;
        if ((flags & 1) != 0) spec.color = static_cast<uint32_t>(r.nextInt());
        if ((flags & 2) != 0) spec.bg = static_cast<uint32_t>(r.nextInt());
        if ((flags & 4) != 0) spec.sizeBits = floatBitsNormalized(static_cast<float>(r.nextDouble()));
        if ((flags & 8) != 0) spec.weight = r.nextInt();
        if ((flags & 16) != 0) spec.italic = r.nextInt() != 0;
        if ((flags & 32) != 0) spec.family = r.stringAt(r.nextInt());
        if ((flags & 256) != 0) spec.baselineBits = floatBitsNormalized(static_cast<float>(r.nextDouble()));
        if ((flags & 512) != 0) {
            spec.inlinePayload = r.stringAt(r.nextInt());
            spec.inlineWBits = floatBitsNormalized(static_cast<float>(r.nextDouble()));
            spec.inlineHBits = floatBitsNormalized(static_cast<float>(r.nextDouble()));
        }
        if ((flags & 1024) != 0) {
            spec.inlinePayload = r.stringAt(r.nextInt());
            spec.inlineWBits = floatBitsNormalized(static_cast<float>(r.nextDouble()));
            spec.inlineHBits = floatBitsNormalized(static_cast<float>(r.nextDouble()));
        }
        outKey.runs.push_back(std::move(spec));
    }
    return r.ok && anyContent;
}

int32_t fillSelectionRectsFromEntry(CachedTextLayoutEntry &entry, int32_t alignment,
                                    double *rectsOut, int32_t utf16Capacity) {
    if (!rectsOut || utf16Capacity <= 0 || !entry.layout) return 0;
    int32_t count = std::min<int32_t>(static_cast<int32_t>(entry.utf16Length), utf16Capacity);
    if (count <= 0) return 0;
    if (entry.lines.empty()) {
        UINT32 lc = 0;
        entry.layout->GetLineMetrics(nullptr, 0, &lc);
        if (lc > 0) {
            entry.lines.resize(lc);
            if (FAILED(entry.layout->GetLineMetrics(entry.lines.data(), lc, &lc))) {
                entry.lines.clear();
            } else {
                entry.lines.resize(lc);
            }
        }
    }
    if (entry.lines.empty()) return 0;

    UINT32 clusterCount = 0;
    entry.layout->GetClusterMetrics(nullptr, 0, &clusterCount);
    if (clusterCount == 0) return 0;
    std::vector<DWRITE_CLUSTER_METRICS> clusters(clusterCount);
    if (FAILED(entry.layout->GetClusterMetrics(clusters.data(), clusterCount, &clusterCount))) {
        return 0;
    }

    int32_t outIdx = 0;
    UINT32 clusterIdx = 0;
    UINT32 textPos = 0;
    float lineY = 0.0f;
    for (size_t l = 0; l < entry.lines.size() && outIdx < count; ++l) {
        auto const &line = entry.lines[l];
        float x = 0.0f;
        float hitY = lineY;
        if (alignment != 0 && line.length > 0) {
            DWRITE_HIT_TEST_METRICS posMetrics{};
            if (SUCCEEDED(entry.layout->HitTestTextPosition(textPos, FALSE, &x, &hitY, &posMetrics))) {
                x = posMetrics.left;
            }
        }
        float rectH = (entry.appliedLineSpacing > 0.0f && line.height > entry.appliedLineSpacing + 1.0f)
            ? (line.height - entry.appliedLineSpacing) : line.height;
        UINT32 lineRemaining = line.length;
        while (lineRemaining > 0 && clusterIdx < clusterCount && outIdx < count) {
            auto const &cluster = clusters[clusterIdx++];
            UINT32 clen = std::max<UINT32>(1, cluster.length);
            float charW = cluster.width / static_cast<float>(clen);
            for (UINT32 j = 0; j < clen && outIdx < count; ++j) {
                rectsOut[outIdx * 4 + 0] = x + charW * static_cast<float>(j);
                rectsOut[outIdx * 4 + 1] = lineY;
                rectsOut[outIdx * 4 + 2] = charW;
                rectsOut[outIdx * 4 + 3] = rectH;
                ++outIdx;
            }
            x += cluster.width;
            lineRemaining = clen <= lineRemaining ? (lineRemaining - clen) : 0;
        }
        textPos += line.length;
        lineY += line.height;
    }
    while (outIdx < count) {
        rectsOut[outIdx * 4 + 0] = 0;
        rectsOut[outIdx * 4 + 1] = lineY;
        rectsOut[outIdx * 4 + 2] = 0;
        rectsOut[outIdx * 4 + 3] = 0;
        ++outIdx;
    }
    return count;
}

winrt::com_ptr<ID2D1PathGeometry> makeUnevenRoundedRect(
    ID2D1Factory1 *factory, D2D1_RECT_F const &r, float tl, float tr, float br, float bl
) {
    float w = r.right - r.left;
    float h = r.bottom - r.top;
    if (w <= 0 || h <= 0) return nullptr;
    float maxR = std::min(w, h) * 0.5f;
    tl = std::clamp(tl, 0.0f, maxR);
    tr = std::clamp(tr, 0.0f, maxR);
    br = std::clamp(br, 0.0f, maxR);
    bl = std::clamp(bl, 0.0f, maxR);

    winrt::com_ptr<ID2D1PathGeometry> geo;
    if (FAILED(factory->CreatePathGeometry(geo.put()))) return nullptr;
    winrt::com_ptr<ID2D1GeometrySink> sink;
    if (FAILED(geo->Open(sink.put()))) return nullptr;
    sink->BeginFigure(D2D1::Point2F(r.left + tl, r.top), D2D1_FIGURE_BEGIN_FILLED);
    sink->AddLine(D2D1::Point2F(r.right - tr, r.top));
    if (tr > 0) sink->AddArc(D2D1::ArcSegment(D2D1::Point2F(r.right, r.top + tr), D2D1::SizeF(tr, tr), 0, D2D1_SWEEP_DIRECTION_CLOCKWISE, D2D1_ARC_SIZE_SMALL));
    sink->AddLine(D2D1::Point2F(r.right, r.bottom - br));
    if (br > 0) sink->AddArc(D2D1::ArcSegment(D2D1::Point2F(r.right - br, r.bottom), D2D1::SizeF(br, br), 0, D2D1_SWEEP_DIRECTION_CLOCKWISE, D2D1_ARC_SIZE_SMALL));
    sink->AddLine(D2D1::Point2F(r.left + bl, r.bottom));
    if (bl > 0) sink->AddArc(D2D1::ArcSegment(D2D1::Point2F(r.left, r.bottom - bl), D2D1::SizeF(bl, bl), 0, D2D1_SWEEP_DIRECTION_CLOCKWISE, D2D1_ARC_SIZE_SMALL));
    sink->AddLine(D2D1::Point2F(r.left, r.top + tl));
    if (tl > 0) sink->AddArc(D2D1::ArcSegment(D2D1::Point2F(r.left + tl, r.top), D2D1::SizeF(tl, tl), 0, D2D1_SWEEP_DIRECTION_CLOCKWISE, D2D1_ARC_SIZE_SMALL));
    sink->EndFigure(D2D1_FIGURE_END_CLOSED);
    sink->Close();
    return geo;
}

winrt::com_ptr<ID2D1PathGeometry> makePathGeometry(
    ID2D1Factory *factory, D2D1_RECT_F rect,
    double const *pathData, size_t count, bool evenOdd) {
    if (!factory || !pathData || count == 0) return nullptr;
    winrt::com_ptr<ID2D1PathGeometry> geo;
    if (FAILED(factory->CreatePathGeometry(geo.put()))) return nullptr;
    winrt::com_ptr<ID2D1GeometrySink> sink;
    if (FAILED(geo->Open(sink.put()))) return nullptr;
    sink->SetFillMode(evenOdd ? D2D1_FILL_MODE_ALTERNATE : D2D1_FILL_MODE_WINDING);
    bool open = false;
    size_t p = 0;
    while (p < count) {
        int32_t kind = static_cast<int32_t>(pathData[p++]);
        if (kind == 0 && p + 2 <= count) {
            if (open) sink->EndFigure(D2D1_FIGURE_END_OPEN);
            float x = rect.left + static_cast<float>(pathData[p++]);
            float y = rect.top + static_cast<float>(pathData[p++]);
            sink->BeginFigure(D2D1::Point2F(x, y), D2D1_FIGURE_BEGIN_FILLED);
            open = true;
        } else if (kind == 1 && p + 2 <= count) {
            float x = rect.left + static_cast<float>(pathData[p++]);
            float y = rect.top + static_cast<float>(pathData[p++]);
            if (open) sink->AddLine(D2D1::Point2F(x, y));
        } else if (kind == 2 && p + 6 <= count) {
            float c1x = rect.left + static_cast<float>(pathData[p++]);
            float c1y = rect.top + static_cast<float>(pathData[p++]);
            float c2x = rect.left + static_cast<float>(pathData[p++]);
            float c2y = rect.top + static_cast<float>(pathData[p++]);
            float x = rect.left + static_cast<float>(pathData[p++]);
            float y = rect.top + static_cast<float>(pathData[p++]);
            if (open) sink->AddBezier(D2D1::BezierSegment(D2D1::Point2F(c1x, c1y), D2D1::Point2F(c2x, c2y), D2D1::Point2F(x, y)));
        } else if (kind == 3 && p + 4 <= count) {
            float cx = rect.left + static_cast<float>(pathData[p++]);
            float cy = rect.top + static_cast<float>(pathData[p++]);
            float x = rect.left + static_cast<float>(pathData[p++]);
            float y = rect.top + static_cast<float>(pathData[p++]);
            if (open) sink->AddQuadraticBezier(D2D1::QuadraticBezierSegment(D2D1::Point2F(cx, cy), D2D1::Point2F(x, y)));
        } else if (kind == 4) {
            if (open) { sink->EndFigure(D2D1_FIGURE_END_CLOSED); open = false; }
        } else {
            break;
        }
    }
    if (open) sink->EndFigure(D2D1_FIGURE_END_OPEN);
    sink->Close();
    return geo;
}

struct ClipSpec {
    int32_t kind = 0; // 0=rect, 1=roundedRect, 2=ellipse, 3=path, 4=opacity, 5=transform2d
    D2D1_RECT_F rect{};
    float tl = 0.0f, tr = 0.0f, br = 0.0f, bl = 0.0f;
    float opacity = 1.0f;
    float centerX = 0.0f, centerY = 0.0f, scaleX = 1.0f, scaleY = 1.0f, rotation = 0.0f;
    bool evenOdd = false;
    size_t pathDoubleOffset = 0;
    size_t pathCount = 0;
};

ClipSpec readClipSpec(CmdReader &r) {
    ClipSpec spec;
    spec.kind = r.nextInt();
    if (spec.kind == 3) {
        spec.evenOdd = r.nextInt() != 0;
        int32_t count = std::max<int32_t>(0, r.nextInt());
        spec.rect = r.nextRect();
        spec.pathDoubleOffset = r.d;
        spec.pathCount = static_cast<size_t>(count);
        for (int32_t k = 0; k < count; ++k) (void)r.nextDouble();
    } else if (spec.kind == 1) {
        spec.rect = r.nextRect();
        spec.tl = static_cast<float>(r.nextDouble());
        spec.tr = static_cast<float>(r.nextDouble());
        spec.br = static_cast<float>(r.nextDouble());
        spec.bl = static_cast<float>(r.nextDouble());
    } else {
        spec.rect = r.nextRect();
    }
    return spec;
}

/// Pushes `spec` onto `dc`. Returns true if pushed via PushAxisAlignedClip, false if PushLayer.
bool pushD2DClip(ID2D1DeviceContext *dc, GpuDevices &dev, EncodedDisplayCommands const &cmd, ClipSpec const &spec) {
    if (dev.d2dFactory) {
        if (spec.kind == 1) {
            float maxR = std::max(0.0f, std::min((spec.rect.right - spec.rect.left) * 0.5f,
                                                 (spec.rect.bottom - spec.rect.top) * 0.5f));
            float tl = std::min(std::max(0.0f, spec.tl), maxR);
            float tr = std::min(std::max(0.0f, spec.tr), maxR);
            float br = std::min(std::max(0.0f, spec.br), maxR);
            float bl = std::min(std::max(0.0f, spec.bl), maxR);
            if (tl > 0.5f || tr > 0.5f || br > 0.5f || bl > 0.5f) {
                if (tl == tr && tr == br && br == bl) {
                    winrt::com_ptr<ID2D1RoundedRectangleGeometry> geo;
                    if (SUCCEEDED(dev.d2dFactory->CreateRoundedRectangleGeometry(
                            D2D1::RoundedRect(spec.rect, tl, tl), geo.put()))) {
                        dc->PushLayer(D2D1::LayerParameters1(spec.rect, geo.get(), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE), nullptr);
                        return false;
                    }
                } else if (auto geo = makeUnevenRoundedRect(dev.d2dFactory.get(), spec.rect, tl, tr, br, bl)) {
                    dc->PushLayer(D2D1::LayerParameters1(spec.rect, geo.get(), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE), nullptr);
                    return false;
                }
            }
        } else if (spec.kind == 2) {
            float rx = std::max(0.0f, (spec.rect.right - spec.rect.left) * 0.5f);
            float ry = std::max(0.0f, (spec.rect.bottom - spec.rect.top) * 0.5f);
            auto center = D2D1::Point2F(spec.rect.left + rx, spec.rect.top + ry);
            winrt::com_ptr<ID2D1EllipseGeometry> geo;
            if (SUCCEEDED(dev.d2dFactory->CreateEllipseGeometry(D2D1::Ellipse(center, rx, ry), geo.put()))) {
                dc->PushLayer(D2D1::LayerParameters1(spec.rect, geo.get(), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE), nullptr);
                return false;
            }
        } else if (spec.kind == 3) {
            if (spec.pathCount == 0) {
                dc->PushAxisAlignedClip(D2D1::RectF(0.0f, 0.0f, 0.0f, 0.0f), D2D1_ANTIALIAS_MODE_ALIASED);
                return true;
            }
            if (spec.pathDoubleOffset + spec.pathCount <= cmd.doubles.size()) {
                if (auto geo = makePathGeometry(dev.d2dFactory.get(), spec.rect,
                                                cmd.doubles.data() + spec.pathDoubleOffset,
                                                spec.pathCount, spec.evenOdd)) {
                    dc->PushLayer(D2D1::LayerParameters1(spec.rect, geo.get(), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE), nullptr);
                    return false;
                }
            }
        }
    }
    dc->PushAxisAlignedClip(spec.rect, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
    return true;
}

struct ClipPushState {
    uint8_t kind = 0; // 0=axisAlignedClip, 1=layer, 2=transform
    D2D1_MATRIX_3X2_F savedTransform{};
};

D2D1::Matrix3x2F makeLocalTransform2D(ClipSpec const &spec) {
    auto pt = D2D1::Point2F(spec.centerX, spec.centerY);
    return D2D1::Matrix3x2F::Scale(spec.scaleX, spec.scaleY, pt)
         * D2D1::Matrix3x2F::Rotation(spec.rotation, pt);
}

ClipPushState pushD2DState(ID2D1DeviceContext *dc, GpuDevices &dev, EncodedDisplayCommands const &cmd, ClipSpec const &spec) {
    if (spec.kind == 4) {
        dc->PushLayer(
            D2D1::LayerParameters1(
                D2D1::InfiniteRect(), nullptr, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE,
                D2D1::IdentityMatrix(), std::clamp(spec.opacity, 0.0f, 1.0f)),
            nullptr);
        return ClipPushState{1, {}};
    }
    if (spec.kind == 5) {
        ClipPushState st{};
        st.kind = 2;
        dc->GetTransform(&st.savedTransform);
        dc->SetTransform(makeLocalTransform2D(spec) * st.savedTransform);
        return st;
    }
    bool axisAligned = pushD2DClip(dc, dev, cmd, spec);
    return ClipPushState{axisAligned ? uint8_t(0) : uint8_t(1), {}};
}

void popD2DState(ID2D1DeviceContext *dc, ClipPushState const &st) {
    if (st.kind == 0) dc->PopAxisAlignedClip();
    else if (st.kind == 1) dc->PopLayer();
    else if (st.kind == 2) dc->SetTransform(st.savedTransform);
}

D2D1_CAP_STYLE mapCap(int32_t cap) {
    return cap == 1 ? D2D1_CAP_STYLE_ROUND : cap == 2 ? D2D1_CAP_STYLE_SQUARE : D2D1_CAP_STYLE_FLAT;
}

D2D1_LINE_JOIN mapJoin(int32_t join) {
    return join == 1 ? D2D1_LINE_JOIN_ROUND : join == 2 ? D2D1_LINE_JOIN_BEVEL : D2D1_LINE_JOIN_MITER;
}

void replayOneCommand(ID2D1DeviceContext *dc, GpuDevices &dev, SolidBrushPool &brushPool,
                      CmdReader &r, bool isDark, std::vector<ClipPushState> *clipStack) {
    auto op = static_cast<Op>(r.nextInt());
    switch (op) {
    case Op::RoundedRect: {
            auto rect = r.nextRect();
            float tl = static_cast<float>(r.nextDouble());
            float tr = static_cast<float>(r.nextDouble());
            float br = static_cast<float>(r.nextDouble());
            float bl = static_cast<float>(r.nextDouble());
            float strokeW = static_cast<float>(r.nextDouble());
            float opacity = static_cast<float>(r.nextDouble());
            auto fill = r.nextBrush(dc, rect, opacity, isDark);
            auto stroke = r.nextBrush(dc, rect, opacity, isDark);
            if (!r.ok || (!fill && (!stroke || strokeW <= 0))) break;

            bool uniform = (tl == tr && tr == br && br == bl);
            if (uniform && tl <= 0.0f) {
                if (fill) dc->FillRectangle(rect, fill.get());
                if (stroke && strokeW > 0) {
                    float half = strokeW * 0.5f;
                    auto inset = D2D1::RectF(rect.left + half, rect.top + half, rect.right - half, rect.bottom - half);
                    dc->DrawRectangle(inset, stroke.get(), strokeW);
                }
            } else if (uniform) {
                float maxR = std::min((rect.right - rect.left) * 0.5f, (rect.bottom - rect.top) * 0.5f);
                float cr = std::min(tl, std::max(0.0f, maxR));
                auto rr = D2D1::RoundedRect(rect, cr, cr);
                if (fill) dc->FillRoundedRectangle(rr, fill.get());
                if (stroke && strokeW > 0) {
                    float half = strokeW * 0.5f;
                    auto inset = D2D1::RoundedRect(
                        D2D1::RectF(rect.left + half, rect.top + half, rect.right - half, rect.bottom - half),
                        std::max(0.0f, cr - half), std::max(0.0f, cr - half));
                    dc->DrawRoundedRectangle(inset, stroke.get(), strokeW);
                }
            } else {
                if (auto geo = makeUnevenRoundedRect(dev.d2dFactory.get(), rect, tl, tr, br, bl)) {
                    if (fill) dc->FillGeometry(geo.get(), fill.get());
                    if (stroke && strokeW > 0) dc->DrawGeometry(geo.get(), stroke.get(), strokeW);
                }
            }
            break;
        }
        case Op::Ellipse: {
            auto rect = r.nextRect();
            float strokeW = static_cast<float>(r.nextDouble());
            float opacity = static_cast<float>(r.nextDouble());
            auto fill = r.nextBrush(dc, rect, opacity, isDark);
            auto stroke = r.nextBrush(dc, rect, opacity, isDark);
            if (!r.ok || (!fill && (!stroke || strokeW <= 0))) break;
            float rx = (rect.right - rect.left) * 0.5f;
            float ry = (rect.bottom - rect.top) * 0.5f;
            auto center = D2D1::Point2F(rect.left + rx, rect.top + ry);
            if (fill) dc->FillEllipse(D2D1::Ellipse(center, rx, ry), fill.get());
            if (stroke && strokeW > 0) {
                float half = strokeW * 0.5f;
                dc->DrawEllipse(D2D1::Ellipse(center, std::max(0.0f, rx - half), std::max(0.0f, ry - half)), stroke.get(), strokeW);
            }
            break;
        }
        case Op::Path: {
            bool evenOdd = r.nextInt() != 0;
            int32_t cmdCount = r.nextInt();
            int32_t dashCount = r.nextInt();
            int32_t cap = r.nextInt();
            int32_t join = r.nextInt();
            auto rect = r.nextRect();
            float strokeW = static_cast<float>(r.nextDouble());
            float dashOffset = static_cast<float>(r.nextDouble());
            float miter = static_cast<float>(r.nextDouble());
            float opacity = static_cast<float>(r.nextDouble());
            std::vector<double> pathData;
            pathData.reserve(std::max<int32_t>(0, cmdCount));
            for (int32_t k = 0; k < cmdCount; ++k) pathData.push_back(r.nextDouble());
            std::vector<float> dashes;
            dashes.reserve(std::max<int32_t>(0, dashCount));
            for (int32_t k = 0; k < dashCount; ++k) dashes.push_back(static_cast<float>(r.nextDouble()));
            auto fill = r.nextBrush(dc, rect, opacity, isDark);
            auto stroke = r.nextBrush(dc, rect, opacity, isDark);
            if (!r.ok || pathData.empty() || (!fill && (!stroke || strokeW <= 0))) break;

            auto geo = makePathGeometry(dev.d2dFactory.get(), rect, pathData.data(), pathData.size(), evenOdd);
            if (!geo) break;

            if (fill) dc->FillGeometry(geo.get(), fill.get());
            if (stroke && strokeW > 0) {
                winrt::com_ptr<ID2D1StrokeStyle> style;
                auto props = D2D1::StrokeStyleProperties(
                    mapCap(cap), mapCap(cap), mapCap(cap), mapJoin(join),
                    std::max(1.0f, miter),
                    dashes.empty() ? D2D1_DASH_STYLE_SOLID : D2D1_DASH_STYLE_CUSTOM, dashOffset);
                dev.d2dFactory->CreateStrokeStyle(props, dashes.empty() ? nullptr : dashes.data(),
                                                  static_cast<UINT32>(dashes.size()), style.put());
                dc->DrawGeometry(geo.get(), stroke.get(), strokeW, style.get());
            }
            break;
        }
        case Op::Image: {
            int32_t pathIdx = r.nextInt();
            int32_t aspect = r.nextInt();
            bool hasTint = r.nextInt() != 0;
            uint32_t tint = static_cast<uint32_t>(r.nextInt());
            auto rect = r.nextRect();
            float opacity = static_cast<float>(r.nextDouble());
            if (!r.ok || opacity <= 0) break;
            auto const &imgPath = r.stringAt(pathIdx);
            float rw = rect.right - rect.left;
            float rh = rect.bottom - rect.top;
            if (endsWithSvg(imgPath)) {
                auto *svg = dev.loadSvg(imgPath);
                if (!svg || !svg->doc || svg->width <= 0 || svg->height <= 0) break;
                D2D1_RECT_F dest = rect;
                bool clipDest = false;
                if (aspect == 0 && rw > 0 && rh > 0) { // fit
                    float s = std::min(rw / svg->width, rh / svg->height);
                    float dw = svg->width * s;
                    float dh = svg->height * s;
                    dest = D2D1::RectF(rect.left + (rw - dw) * 0.5f, rect.top + (rh - dh) * 0.5f,
                                       rect.left + (rw + dw) * 0.5f, rect.top + (rh + dh) * 0.5f);
                } else if (aspect == 1 && rw > 0 && rh > 0) { // fill
                    float s = std::max(rw / svg->width, rh / svg->height);
                    float dw = svg->width * s;
                    float dh = svg->height * s;
                    dest = D2D1::RectF(rect.left + (rw - dw) * 0.5f, rect.top + (rh - dh) * 0.5f,
                                       rect.left + (rw + dw) * 0.5f, rect.top + (rh + dh) * 0.5f);
                    clipDest = true;
                } else if (aspect == 3) { // center
                    float dw = svg->width;
                    float dh = svg->height;
                    dest = D2D1::RectF(rect.left + (rw - dw) * 0.5f, rect.top + (rh - dh) * 0.5f,
                                       rect.left + (rw + dw) * 0.5f, rect.top + (rh + dh) * 0.5f);
                    clipDest = (dw > rw || dh > rh);
                }
                float destW = dest.right - dest.left;
                float destH = dest.bottom - dest.top;
                if (destW <= 0 || destH <= 0) break;
                float dpiX = 96.0f, dpiY = 96.0f;
                dc->GetDpi(&dpiX, &dpiY);
                float dpiScale = std::max(1.0f, dpiX / 96.0f);
                uint32_t pxW = static_cast<uint32_t>(std::ceil(destW * dpiScale));
                uint32_t pxH = static_cast<uint32_t>(std::ceil(destH * dpiScale));
                auto *svgBmp = dev.rasterizeSvg(imgPath, pxW, pxH);
                if (!svgBmp) break;
                if (clipDest) dc->PushAxisAlignedClip(rect, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
                if (hasTint) {
                    winrt::com_ptr<ID2D1SolidColorBrush> tintBrush;
                    if (SUCCEEDED(dc->CreateSolidColorBrush(argbToColorF(tint, opacity), tintBrush.put()))) {
                        auto prevAA = dc->GetAntialiasMode();
                        dc->SetAntialiasMode(D2D1_ANTIALIAS_MODE_ALIASED);
                        dc->FillOpacityMask(svgBmp, tintBrush.get(), D2D1_OPACITY_MASK_CONTENT_GRAPHICS, &dest);
                        dc->SetAntialiasMode(prevAA);
                    }
                } else {
                    dc->DrawBitmap(svgBmp, dest, opacity, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR);
                }
                if (clipDest) dc->PopAxisAlignedClip();
                break;
            }
            ID2D1Bitmap1 *bmp = nullptr;
            if (imgPath.rfind(L"mem:", 0) == 0) {
                int64_t memID = std::wcstoll(imgPath.c_str() + 4, nullptr, 10);
                bmp = dev.loadMemoryBitmap(dc, memID);
            } else {
                bmp = dev.loadBitmap(dc, imgPath);
            }
            if (!bmp) break;
            auto bmpSize = bmp->GetSize();
            if (bmpSize.width <= 0 || bmpSize.height <= 0) break;
            D2D1_RECT_F dest = rect;
            bool clipDest = false;
            if (aspect == 0 && rw > 0 && rh > 0) { // fit
                float s = std::min(rw / bmpSize.width, rh / bmpSize.height);
                float dw = bmpSize.width * s;
                float dh = bmpSize.height * s;
                dest = D2D1::RectF(rect.left + (rw - dw) * 0.5f, rect.top + (rh - dh) * 0.5f,
                                   rect.left + (rw + dw) * 0.5f, rect.top + (rh + dh) * 0.5f);
            } else if (aspect == 1 && rw > 0 && rh > 0) { // fill
                float s = std::max(rw / bmpSize.width, rh / bmpSize.height);
                float dw = bmpSize.width * s;
                float dh = bmpSize.height * s;
                dest = D2D1::RectF(rect.left + (rw - dw) * 0.5f, rect.top + (rh - dh) * 0.5f,
                                   rect.left + (rw + dw) * 0.5f, rect.top + (rh + dh) * 0.5f);
                clipDest = true;
            } else if (aspect == 3) { // center
                float dw = bmpSize.width;
                float dh = bmpSize.height;
                dest = D2D1::RectF(rect.left + (rw - dw) * 0.5f, rect.top + (rh - dh) * 0.5f,
                                   rect.left + (rw + dw) * 0.5f, rect.top + (rh + dh) * 0.5f);
                clipDest = (dw > rw || dh > rh);
            }
            if (clipDest) dc->PushAxisAlignedClip(rect, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
            if (hasTint) {
                winrt::com_ptr<ID2D1SolidColorBrush> tintBrush;
                if (SUCCEEDED(dc->CreateSolidColorBrush(argbToColorF(tint, opacity), tintBrush.put()))) {
                    auto prevAA = dc->GetAntialiasMode();
                    dc->SetAntialiasMode(D2D1_ANTIALIAS_MODE_ALIASED);
                    dc->FillOpacityMask(bmp, tintBrush.get(), D2D1_OPACITY_MASK_CONTENT_GRAPHICS, &dest);
                    dc->SetAntialiasMode(prevAA);
                }
            } else {
                dc->DrawBitmap(bmp, dest, opacity, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR);
            }
            if (clipDest) dc->PopAxisAlignedClip();
            break;
        }
        case Op::Symbol: {
            int32_t glyphIdx = r.nextInt();
            int32_t weight = r.nextInt();
            uint32_t tint = static_cast<uint32_t>(r.nextInt());
            if (tint == 0) tint = isDark ? 0xFFFFFFFFu : 0xE4000000u;
            auto rect = r.nextRect();
            float fontSize = static_cast<float>(r.nextDouble());
            float opacity = static_cast<float>(r.nextDouble());
            if (!r.ok || opacity <= 0) break;
            auto const &glyph = r.stringAt(glyphIdx);
            if (glyph.empty()) break;
            static const std::wstring fluentFamily = L"Segoe Fluent Icons";
            float rw = std::max(1.0f, rect.right - rect.left);
            float rh = std::max(1.0f, rect.bottom - rect.top);
            TextLayoutKey symKey;
            symKey.defaultFamily = fluentFamily;
            symKey.defaultFontSizeBits = floatBitsNormalized(fontSize);
            symKey.defaultWeight = weight;
            symKey.defaultItalic = false;
            symKey.alignment = 1;
            symKey.vAlign = 1;
            symKey.lineLimit = -2;
            symKey.maxWBits = floatBitsNormalized(rw);
            symKey.maxHBits = floatBitsNormalized(rh);
            CachedRunSpec symRun;
            symRun.text = glyph;
            symKey.runs.push_back(std::move(symRun));
            if (auto entry = getOrCreateTextLayout(dev, symKey); entry && entry->layout) {
                if (auto *brush = brushPool.get(tint, opacity)) {
                    dc->DrawTextLayout(D2D1::Point2F(rect.left, rect.top), entry->layout.get(), brush,
                                       D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
                }
            }
            break;
        }
        case Op::Text: {
            D2D1_RECT_F rect{};
            uint32_t defaultColor = 0;
            float opacity = 1.0f;
            TextLayoutKey key;
            if (!parseOpTextPayload(r, dev, rect, defaultColor, opacity, key) || opacity <= 0.0f) break;
            if (defaultColor == 0) defaultColor = isDark ? 0xFFFFFFFFu : 0xE4000000u;

            auto entry = getOrCreateTextLayout(dev, key);
            if (!entry || !entry->layout) break;

            uint32_t opacityQuant = static_cast<uint32_t>(std::clamp(static_cast<int>(opacity * 65535.0f + 0.5f), 0, 65535));
            std::vector<ColoredRangeSpec> dynamicColorRanges;
            std::vector<ColoredRangeSpec> const *activeColors = &entry->coloredRanges;
            uint64_t desiredColorHash = entry->ownColorHash;
            if (key.vAlign == 0 && !(key.lineLimit == 1 && (key.truncation == 1 || key.truncation == 2))
                && isColorOnlyShapingRuns(key.runs)) {
                uint32_t cursor = 0;
                for (auto const &spec : key.runs) {
                    uint32_t len = static_cast<uint32_t>(spec.text.size());
                    if (len > 0 && (spec.flags & 1) != 0) {
                        dynamicColorRanges.push_back(ColoredRangeSpec{DWRITE_TEXT_RANGE{cursor, len}, spec.color});
                    }
                    cursor += len;
                }
                activeColors = &dynamicColorRanges;
                desiredColorHash = hashColoredRanges(dynamicColorRanges);
            }
            bool needsDrawLock = !activeColors->empty() || entry->appliedColorHash != 0;
            std::unique_lock<std::mutex> drawLock;
            if (needsDrawLock) drawLock = std::unique_lock<std::mutex>(entry->drawMutex);

            if (entry->appliedColorHash != desiredColorHash
                || (!activeColors->empty()
                    && (entry->appliedBrushOpacityQuant != opacityQuant || entry->brushDeviceGen != dev.generation))) {
                if (entry->appliedColorHash != 0) {
                    entry->layout->SetDrawingEffect(nullptr, DWRITE_TEXT_RANGE{0, entry->utf16Length});
                }
                for (auto const &cr : *activeColors) {
                    if (auto *b = brushPool.get(cr.argb, opacity)) {
                        entry->layout->SetDrawingEffect(b, cr.range);
                    }
                }
                entry->appliedColorHash = desiredColorHash;
                entry->appliedBrushOpacityQuant = opacityQuant;
                entry->brushDeviceGen = dev.generation;
            }

            float rectW = rect.right - rect.left;
            float rectH = rect.bottom - rect.top;
            bool needsVertClip = (key.lineLimit > 0 || (rectH > 0.0f && rectH + 0.5f < entry->layoutHeight));
            bool needsHorizClip = (rectW > 0.0f && rectW + 0.5f < entry->layoutWidth);
            bool needsTextClip = needsVertClip || needsHorizClip;
            if (needsTextClip) {
                dc->PushAxisAlignedClip(rect, D2D1_ANTIALIAS_MODE_ALIASED);
            }

            for (auto const &bg : entry->bgRects) {
                if (auto *bgBrush = brushPool.get(bg.argb, opacity)) {
                    dc->FillRectangle(D2D1::RectF(rect.left + bg.rect.left, rect.top + bg.rect.top,
                                                  rect.left + bg.rect.right, rect.top + bg.rect.bottom), bgBrush);
                }
            }

            if (auto *defaultBrush = brushPool.get(defaultColor, opacity)) {
                auto drawOpts = D2D1_DRAW_TEXT_OPTIONS_NONE;
                if (entry->hasPotentialColorGlyphs) drawOpts |= D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT;
                dc->DrawTextLayout(D2D1::Point2F(rect.left, rect.top), entry->layout.get(), defaultBrush, drawOpts);
            }
            if (drawLock.owns_lock()) drawLock.unlock();

            for (auto const &item : entry->inlineDraws) {
                D2D1_RECT_F dest = D2D1::RectF(
                    rect.left + item.relX, rect.top + item.relY,
                    rect.left + item.relX + item.width, rect.top + item.relY + item.height);
                if (dest.right <= dest.left || dest.bottom <= dest.top) continue;
                if (item.kind == InlineDrawKind::Image) {
                    if (endsWithSvg(item.payload)) {
                        float dpiX = 96.0f, dpiY = 96.0f;
                        dc->GetDpi(&dpiX, &dpiY);
                        float dpiScale = std::max(1.0f, dpiX / 96.0f);
                        uint32_t pxW = static_cast<uint32_t>(std::ceil(item.width * dpiScale));
                        uint32_t pxH = static_cast<uint32_t>(std::ceil(item.height * dpiScale));
                        if (auto *svgBmp = dev.rasterizeSvg(item.payload, pxW, pxH)) {
                            dc->DrawBitmap(svgBmp, dest, opacity, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR);
                        }
                    } else {
                        ID2D1Bitmap1 *bmp = nullptr;
                        if (item.payload.rfind(L"mem:", 0) == 0) {
                            int64_t memID = std::wcstoll(item.payload.c_str() + 4, nullptr, 10);
                            bmp = dev.loadMemoryBitmap(dc, memID);
                        } else {
                            bmp = dev.loadBitmap(dc, item.payload);
                        }
                        if (bmp) {
                            dc->DrawBitmap(bmp, dest, opacity, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR);
                        }
                    }
                } else if (item.kind == InlineDrawKind::Symbol) {
                    static const std::wstring fluentFamily = L"Segoe Fluent Icons";
                    uint32_t symColor = item.hasColor ? item.color : defaultColor;
                    if (symColor == 0) symColor = isDark ? 0xFFFFFFFFu : 0xE4000000u;
                    if (auto symFmt = dev.makeTextFormat(fluentFamily, item.fontSize, item.weight, false, 1, true, true)) {
                        if (auto *symBrush = brushPool.get(symColor, opacity)) {
                            dc->DrawText(item.payload.c_str(), static_cast<UINT32>(item.payload.size()),
                                         symFmt.get(), dest, symBrush);
                        }
                    }
                } else if (item.kind == InlineDrawKind::ShiftedText && item.subLayout) {
                    uint32_t subColor = item.hasColor ? item.color : defaultColor;
                    if (subColor == 0) subColor = isDark ? 0xFFFFFFFFu : 0xE4000000u;
                    if (auto *subBrush = brushPool.get(subColor, opacity)) {
                        dc->DrawTextLayout(D2D1::Point2F(dest.left, dest.top), item.subLayout.get(), subBrush,
                                           D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
                    }
                }
            }

            if (needsTextClip) {
                dc->PopAxisAlignedClip();
            }
            break;
        }
        case Op::PushClip: {
            auto spec = readClipSpec(r);
            if (clipStack && r.ok) {
                clipStack->push_back(pushD2DState(dc, dev, r.cmd, spec));
            }
            break;
        }
        case Op::PopClip: {
            if (clipStack && !clipStack->empty()) {
                auto st = clipStack->back();
                clipStack->pop_back();
                popD2DState(dc, st);
            }
            break;
        }
        case Op::PushOpacity: {
            ClipSpec spec{};
            spec.kind = 4;
            spec.rect = r.nextRect();
            spec.opacity = static_cast<float>(r.nextDouble());
            if (clipStack && r.ok) {
                clipStack->push_back(pushD2DState(dc, dev, r.cmd, spec));
            }
            break;
        }
        case Op::PopOpacity: {
            if (clipStack && !clipStack->empty()) {
                auto st = clipStack->back();
                clipStack->pop_back();
                popD2DState(dc, st);
            }
            break;
        }
        case Op::PushTransform: {
            ClipSpec spec{};
            spec.kind = 5;
            spec.centerX = static_cast<float>(r.nextDouble());
            spec.centerY = static_cast<float>(r.nextDouble());
            spec.scaleX = static_cast<float>(r.nextDouble());
            spec.scaleY = static_cast<float>(r.nextDouble());
            spec.rotation = static_cast<float>(r.nextDouble());
            if (clipStack && r.ok) {
                clipStack->push_back(pushD2DState(dc, dev, r.cmd, spec));
            }
            break;
        }
        case Op::PopTransform: {
            if (clipStack && !clipStack->empty()) {
                auto st = clipStack->back();
                clipStack->pop_back();
                popD2DState(dc, st);
            }
            break;
        }
    }
}

void replayCommands(ID2D1DeviceContext *dc, EncodedDisplayCommands const &cmd, bool isDark) {
    auto &dev = gpu();
    SolidBrushPool brushPool{dc};
    CmdReader r{cmd, &brushPool};
    std::vector<ClipPushState> clipStack;

    while (r.more()) {
        replayOneCommand(dc, dev, brushPool, r, isDark, &clipStack);
    }
    while (!clipStack.empty()) {
        auto st = clipStack.back();
        clipStack.pop_back();
        popD2DState(dc, st);
    }
}

struct FnvHasher {
    uint64_t h = 14695981039346656037ull;

    void addBytes(void const *data, size_t len) {
        auto const *p = static_cast<uint8_t const *>(data);
        for (size_t i = 0; i < len; ++i) {
            h ^= static_cast<uint64_t>(p[i]);
            h *= 1099511628211ull;
        }
    }
    void addInt(int32_t v) { addBytes(&v, sizeof(v)); }
    void addUInt32(uint32_t v) { addBytes(&v, sizeof(v)); }
    void addUInt64(uint64_t v) { addBytes(&v, sizeof(v)); }
    void addFloat(float v) {
        if (v == 0.0f) v = 0.0f;
        addBytes(&v, sizeof(v));
    }
    void addDouble(double v) {
        if (v == 0.0) v = 0.0;
        addBytes(&v, sizeof(v));
    }
    void addWString(std::wstring const &s) {
        uint32_t len = static_cast<uint32_t>(s.size());
        addUInt32(len);
        if (len > 0) addBytes(s.data(), len * sizeof(wchar_t));
    }
};

struct IndexedClipNode {
    ClipSpec spec;
    int32_t parent = -1;
    D2D1_RECT_F intersectedRect{};
    uint64_t chainHash = 0;
    bool hasClipBounds = false;
};

struct IndexedDrawCmd {
    size_t intOffset = 0;
    size_t doubleOffset = 0;
    D2D1_RECT_F bounds{};
    int32_t clipChain = -1;
    uint64_t hash = 0;
};

D2D1_RECT_F expandRect(D2D1_RECT_F const &r, float pad) {
    return D2D1::RectF(r.left - pad, r.top - pad, r.right + pad, r.bottom + pad);
}

D2D1_RECT_F intersectRect(D2D1_RECT_F const &a, D2D1_RECT_F const &b) {
    return D2D1::RectF(std::max(a.left, b.left), std::max(a.top, b.top),
                       std::min(a.right, b.right), std::min(a.bottom, b.bottom));
}

D2D1_RECT_F transformRect(D2D1_RECT_F const &r, D2D1::Matrix3x2F const &m) {
    auto p0 = m.TransformPoint(D2D1::Point2F(r.left, r.top));
    auto p1 = m.TransformPoint(D2D1::Point2F(r.right, r.top));
    auto p2 = m.TransformPoint(D2D1::Point2F(r.left, r.bottom));
    auto p3 = m.TransformPoint(D2D1::Point2F(r.right, r.bottom));
    float minX = std::min(std::min(p0.x, p1.x), std::min(p2.x, p3.x));
    float minY = std::min(std::min(p0.y, p1.y), std::min(p2.y, p3.y));
    float maxX = std::max(std::max(p0.x, p1.x), std::max(p2.x, p3.x));
    float maxY = std::max(std::max(p0.y, p1.y), std::max(p2.y, p3.y));
    return D2D1::RectF(minX, minY, maxX, maxY);
}

/// 0 = strictly inside clip (no clip needed),
/// 1 = disjoint from rounded corners (axis-aligned PushAxisAlignedClip is exact),
/// 2 = overlaps curved corner / ellipse / path / opacity / transform (must preserve).
int clipNeedForBounds(ClipSpec const &spec, D2D1_RECT_F const &b) {
    if (spec.kind == 4 || spec.kind == 5) return 2;
    auto const &r = spec.rect;
    bool insideRect = (b.left >= r.left && b.top >= r.top && b.right <= r.right && b.bottom <= r.bottom);
    if (spec.kind == 0) return insideRect ? 0 : 1;
    if (spec.kind == 1) {
        float maxR = std::max(0.0f, std::min((r.right - r.left) * 0.5f, (r.bottom - r.top) * 0.5f));
        float tl = std::min(std::max(0.0f, spec.tl), maxR);
        float tr = std::min(std::max(0.0f, spec.tr), maxR);
        float br = std::min(std::max(0.0f, spec.br), maxR);
        float bl = std::min(std::max(0.0f, spec.bl), maxR);
        bool touchesTL = tl > 0.5f && (b.left < r.left + tl && b.top < r.top + tl && b.right > r.left && b.bottom > r.top);
        bool touchesTR = tr > 0.5f && (b.right > r.right - tr && b.top < r.top + tr && b.left < r.right && b.bottom > r.top);
        bool touchesBR = br > 0.5f && (b.right > r.right - br && b.bottom > r.bottom - br && b.left < r.right && b.top < r.bottom);
        bool touchesBL = bl > 0.5f && (b.left < r.left + bl && b.bottom > r.bottom - bl && b.right > r.left && b.top < r.bottom);
        if (!touchesTL && !touchesTR && !touchesBR && !touchesBL) {
            return insideRect ? 0 : 1;
        }
        return 2;
    }
    return 2;
}

bool skipAndHashBrush(CmdReader &r, FnvHasher &hasher) {
    int32_t kind = r.nextInt();
    hasher.addInt(kind);
    if (!r.ok || kind == 0) return false;
    if (kind == 1) {
        int32_t argb = r.nextInt();
        hasher.addInt(argb);
        return ((static_cast<uint32_t>(argb) >> 24) & 0xFF) != 0;
    }
    if (kind == 2 || kind == 3) {
        int32_t count = r.nextInt();
        hasher.addInt(count);
        for (int g = 0; g < 4; ++g) hasher.addDouble(r.nextDouble());
        bool anyVisible = false;
        for (int32_t k = 0; k < count; ++k) {
            int32_t argb = r.nextInt();
            double off = r.nextDouble();
            hasher.addInt(argb);
            hasher.addDouble(off);
            if (((static_cast<uint32_t>(argb) >> 24) & 0xFF) != 0) anyVisible = true;
        }
        return count > 0 && anyVisible;
    }
    return false;
}

std::vector<IndexedDrawCmd> buildIndexedCommands(
    EncodedDisplayCommands const &cmd, std::vector<IndexedClipNode> &clipsOut) {
    std::vector<IndexedDrawCmd> out;
    clipsOut.clear();
    if (cmd.ints.empty()) return out;
    out.reserve(cmd.ints.size() / 6 + 4);
    CmdReader r{cmd, nullptr};
    std::vector<int32_t> activeClips;
    std::vector<D2D1::Matrix3x2F> transformStack;
    D2D1::Matrix3x2F activeTransform = D2D1::Matrix3x2F::Identity();

    auto readHashedRect = [&](FnvHasher &hasher) -> D2D1_RECT_F {
        double x = r.nextDouble();
        double y = r.nextDouble();
        double w = r.nextDouble();
        double h = r.nextDouble();
        hasher.addDouble(x);
        hasher.addDouble(y);
        hasher.addDouble(w);
        hasher.addDouble(h);
        float fx = static_cast<float>(x);
        float fy = static_cast<float>(y);
        float fw = std::max(0.0f, static_cast<float>(w));
        float fh = std::max(0.0f, static_cast<float>(h));
        return D2D1::RectF(fx, fy, fx + fw, fy + fh);
    };

    auto pushIndexed = [&](size_t iStart, size_t dStart, D2D1_RECT_F bounds, D2D1_RECT_F tightBounds, FnvHasher &hasher) {
        if (!r.ok) return;
        bool hasTransform = !transformStack.empty();
        if (hasTransform) {
            bounds = transformRect(bounds, activeTransform);
        }
        int32_t clipChain = activeClips.empty() ? -1 : activeClips.back();
        if (clipChain >= 0) {
            if (!hasTransform) {
                // Check whether every clip in the active stack is redundant or
                // reducible to an axis-aligned rect clip for this command's tight bounds,
                // eliminating expensive Direct2D PushLayer off-screen render targets for
                // padded cards, message bubbles, and code blocks with zero visual change.
                bool allDrop = true;
                bool anySimplify = false;
                for (int32_t cIdx : activeClips) {
                    int need = clipNeedForBounds(clipsOut[static_cast<size_t>(cIdx)].spec, tightBounds);
                    if (need != 0) allDrop = false;
                    if (need == 0 || (need == 1 && clipsOut[static_cast<size_t>(cIdx)].spec.kind != 0)) {
                        anySimplify = true;
                    }
                }
                if (allDrop) {
                    clipChain = -1;
                } else if (anySimplify) {
                    auto const &topClip = clipsOut[static_cast<size_t>(clipChain)];
                    D2D1_RECT_F clippedBounds = topClip.hasClipBounds
                        ? intersectRect(bounds, topClip.intersectedRect) : bounds;
                    int32_t simplifiedParent = -1;
                    for (int32_t cIdx : activeClips) {
                        auto const &orig = clipsOut[static_cast<size_t>(cIdx)];
                        int need = clipNeedForBounds(orig.spec, tightBounds);
                        if (need == 0) continue;
                        bool parentHasClip = simplifiedParent >= 0
                            && clipsOut[static_cast<size_t>(simplifiedParent)].hasClipBounds;
                        if (need == 1 && orig.spec.kind != 0) {
                            ClipSpec rectSpec{};
                            rectSpec.kind = 0;
                            rectSpec.rect = orig.spec.rect;
                            D2D1_RECT_F inter = parentHasClip
                                ? intersectRect(clipsOut[static_cast<size_t>(simplifiedParent)].intersectedRect, rectSpec.rect)
                                : rectSpec.rect;
                            FnvHasher ch;
                            if (simplifiedParent >= 0) ch.addUInt64(clipsOut[static_cast<size_t>(simplifiedParent)].chainHash);
                            ch.addInt(0);
                            ch.addFloat(rectSpec.rect.left);
                            ch.addFloat(rectSpec.rect.top);
                            ch.addFloat(rectSpec.rect.right);
                            ch.addFloat(rectSpec.rect.bottom);
                            int32_t newIdx = static_cast<int32_t>(clipsOut.size());
                            clipsOut.push_back(IndexedClipNode{rectSpec, simplifiedParent, inter, ch.h, true});
                            simplifiedParent = newIdx;
                        } else if (simplifiedParent == orig.parent) {
                            simplifiedParent = cIdx;
                        } else {
                            bool nodeHasClip = (orig.spec.kind != 4 && orig.spec.kind != 5) || parentHasClip;
                            D2D1_RECT_F inter = (orig.spec.kind == 4 || orig.spec.kind == 5)
                                ? (parentHasClip ? clipsOut[static_cast<size_t>(simplifiedParent)].intersectedRect : D2D1_RECT_F{})
                                : (parentHasClip
                                    ? intersectRect(clipsOut[static_cast<size_t>(simplifiedParent)].intersectedRect, orig.spec.rect)
                                    : orig.spec.rect);
                            FnvHasher ch;
                            if (simplifiedParent >= 0) ch.addUInt64(clipsOut[static_cast<size_t>(simplifiedParent)].chainHash);
                            ch.addUInt64(orig.chainHash);
                            int32_t newIdx = static_cast<int32_t>(clipsOut.size());
                            clipsOut.push_back(IndexedClipNode{orig.spec, simplifiedParent, inter, ch.h, nodeHasClip});
                            simplifiedParent = newIdx;
                        }
                    }
                    clipChain = simplifiedParent;
                    bounds = clippedBounds;
                } else if (clipsOut[static_cast<size_t>(clipChain)].hasClipBounds) {
                    bounds = intersectRect(bounds, clipsOut[static_cast<size_t>(clipChain)].intersectedRect);
                }
            } else if (clipsOut[static_cast<size_t>(clipChain)].hasClipBounds) {
                bounds = intersectRect(bounds, clipsOut[static_cast<size_t>(clipChain)].intersectedRect);
            }
        }
        if (clipChain >= 0) {
            hasher.addInt(1);
            hasher.addUInt64(clipsOut[static_cast<size_t>(clipChain)].chainHash);
        } else {
            hasher.addInt(0);
        }
        if (bounds.left >= bounds.right || bounds.top >= bounds.bottom) return;
        out.push_back(IndexedDrawCmd{iStart, dStart, bounds, clipChain, hasher.h});
    };

    while (r.more()) {
        size_t iStart = r.i;
        size_t dStart = r.d;
        int32_t rawOp = r.nextInt();
        auto op = static_cast<Op>(rawOp);
        FnvHasher hasher;
        hasher.addInt(rawOp);

        switch (op) {
        case Op::RoundedRect: {
            auto rect = readHashedRect(hasher);
            for (int k = 0; k < 4; ++k) hasher.addDouble(r.nextDouble());
            double strokeW = r.nextDouble();
            double opacity = r.nextDouble();
            hasher.addDouble(strokeW);
            hasher.addDouble(opacity);
            bool hasFill = skipAndHashBrush(r, hasher);
            bool hasStroke = skipAndHashBrush(r, hasher);
            if (opacity <= 0.0 || (!hasFill && (!hasStroke || strokeW <= 0.0))) break;
            float strokePad = (hasStroke && strokeW > 0.0) ? static_cast<float>(strokeW) : 0.0f;
            pushIndexed(iStart, dStart, expandRect(rect, std::max(1.0f, strokePad)),
                        strokePad > 0.0f ? expandRect(rect, strokePad * 0.5f) : rect, hasher);
            break;
        }
        case Op::Ellipse: {
            auto rect = readHashedRect(hasher);
            double strokeW = r.nextDouble();
            double opacity = r.nextDouble();
            hasher.addDouble(strokeW);
            hasher.addDouble(opacity);
            bool hasFill = skipAndHashBrush(r, hasher);
            bool hasStroke = skipAndHashBrush(r, hasher);
            if (opacity <= 0.0 || (!hasFill && (!hasStroke || strokeW <= 0.0))) break;
            float strokePad = (hasStroke && strokeW > 0.0) ? static_cast<float>(strokeW) : 0.0f;
            pushIndexed(iStart, dStart, expandRect(rect, std::max(1.0f, strokePad)),
                        strokePad > 0.0f ? expandRect(rect, strokePad * 0.5f) : rect, hasher);
            break;
        }
        case Op::Path: {
            int32_t evenOdd = r.nextInt();
            int32_t cmdCount = r.nextInt();
            int32_t dashCount = r.nextInt();
            int32_t cap = r.nextInt();
            int32_t join = r.nextInt();
            hasher.addInt(evenOdd);
            hasher.addInt(cmdCount);
            hasher.addInt(dashCount);
            hasher.addInt(cap);
            hasher.addInt(join);
            auto rect = readHashedRect(hasher);
            double strokeW = r.nextDouble();
            double dashOffset = r.nextDouble();
            double miter = r.nextDouble();
            double opacity = r.nextDouble();
            hasher.addDouble(strokeW);
            hasher.addDouble(dashOffset);
            hasher.addDouble(miter);
            hasher.addDouble(opacity);
            std::vector<double> pathData;
            pathData.reserve(std::max<int32_t>(0, cmdCount));
            for (int32_t k = 0; k < cmdCount; ++k) {
                double v = r.nextDouble();
                hasher.addDouble(v);
                pathData.push_back(v);
            }
            for (int32_t k = 0; k < dashCount; ++k) hasher.addDouble(r.nextDouble());
            bool hasFill = skipAndHashBrush(r, hasher);
            bool hasStroke = skipAndHashBrush(r, hasher);
            if (!r.ok || pathData.empty() || opacity <= 0.0 || (!hasFill && (!hasStroke || strokeW <= 0.0))) break;
            float minX = rect.left, minY = rect.top, maxX = rect.right, maxY = rect.bottom;
            auto includePt = [&](float px, float py) {
                minX = std::min(minX, px); minY = std::min(minY, py);
                maxX = std::max(maxX, px); maxY = std::max(maxY, py);
            };
            size_t p = 0;
            while (p < pathData.size()) {
                int32_t kind = static_cast<int32_t>(pathData[p++]);
                if ((kind == 0 || kind == 1) && p + 2 <= pathData.size()) {
                    float px = rect.left + static_cast<float>(pathData[p++]);
                    float py = rect.top + static_cast<float>(pathData[p++]);
                    includePt(px, py);
                } else if (kind == 2 && p + 6 <= pathData.size()) {
                    for (int c = 0; c < 3; ++c) {
                        float px = rect.left + static_cast<float>(pathData[p++]);
                        float py = rect.top + static_cast<float>(pathData[p++]);
                        includePt(px, py);
                    }
                } else if (kind == 3 && p + 4 <= pathData.size()) {
                    for (int c = 0; c < 2; ++c) {
                        float px = rect.left + static_cast<float>(pathData[p++]);
                        float py = rect.top + static_cast<float>(pathData[p++]);
                        includePt(px, py);
                    }
                } else if (kind == 4) {
                    // close
                } else {
                    break;
                }
            }
            float pad = std::max(2.0f, static_cast<float>(strokeW) * std::clamp(static_cast<float>(miter), 1.0f, 10.0f));
            auto pathBounds = D2D1::RectF(minX - pad, minY - pad, maxX + pad, maxY + pad);
            pushIndexed(iStart, dStart, pathBounds, pathBounds, hasher);
            break;
        }
        case Op::Image: {
            int32_t pathIdx = r.nextInt();
            int32_t aspect = r.nextInt();
            int32_t hasTint = r.nextInt();
            int32_t tint = r.nextInt();
            hasher.addWString(r.stringAt(pathIdx));
            hasher.addInt(aspect);
            hasher.addInt(hasTint);
            hasher.addInt(tint);
            auto rect = readHashedRect(hasher);
            double opacity = r.nextDouble();
            hasher.addDouble(opacity);
            if (opacity <= 0.0) break;
            pushIndexed(iStart, dStart, expandRect(rect, 1.0f), rect, hasher);
            break;
        }
        case Op::Symbol: {
            int32_t glyphIdx = r.nextInt();
            int32_t weight = r.nextInt();
            int32_t tint = r.nextInt();
            hasher.addWString(r.stringAt(glyphIdx));
            hasher.addInt(weight);
            hasher.addInt(tint);
            auto rect = readHashedRect(hasher);
            double fontSize = r.nextDouble();
            double opacity = r.nextDouble();
            hasher.addDouble(fontSize);
            hasher.addDouble(opacity);
            if (opacity <= 0.0) break;
            pushIndexed(iStart, dStart, expandRect(rect, std::max(4.0f, static_cast<float>(fontSize) * 0.5f)), rect, hasher);
            break;
        }
        case Op::Text: {
            int32_t runCount = r.nextInt();
            int32_t rawAlign = r.nextInt();
            int32_t lineLimit = r.nextInt();
            int32_t defaultColor = r.nextInt();
            int32_t defaultWeight = r.nextInt();
            int32_t defaultItalic = r.nextInt();
            int32_t familyIdx = r.nextInt();
            hasher.addInt(runCount);
            hasher.addInt(rawAlign);
            hasher.addInt(lineLimit);
            hasher.addInt(defaultColor);
            hasher.addInt(defaultWeight);
            hasher.addInt(defaultItalic);
            hasher.addWString(r.stringAt(familyIdx));
            auto rect = readHashedRect(hasher);
            double lineSpacing = r.nextDouble();
            double lineHeight = r.nextDouble();
            double characterSpacing = r.nextDouble();
            double defaultFontSize = r.nextDouble();
            double opacity = r.nextDouble();
            hasher.addDouble(lineSpacing);
            hasher.addDouble(lineHeight);
            hasher.addDouble(characterSpacing);
            hasher.addDouble(defaultFontSize);
            hasher.addDouble(opacity);
            bool nonEmpty = false;
            float maxPad = 4.0f;
            for (int32_t k = 0; k < runCount; ++k) {
                int32_t txtIdx = r.nextInt();
                int32_t flags = r.nextInt();
                auto const &piece = r.stringAt(txtIdx);
                if (!piece.empty() || (flags & (512 | 1024)) != 0) nonEmpty = true;
                hasher.addWString(piece);
                hasher.addInt(flags);
                if ((flags & 1) != 0) hasher.addInt(r.nextInt());
                if ((flags & 2) != 0) hasher.addInt(r.nextInt());
                if ((flags & 4) != 0) hasher.addDouble(r.nextDouble());
                if ((flags & 8) != 0) hasher.addInt(r.nextInt());
                if ((flags & 16) != 0) hasher.addInt(r.nextInt());
                if ((flags & 32) != 0) hasher.addWString(r.stringAt(r.nextInt()));
                if ((flags & 256) != 0) {
                    double bo = r.nextDouble();
                    hasher.addDouble(bo);
                    maxPad = std::max(maxPad, static_cast<float>(std::abs(bo)) + 4.0f);
                }
                if ((flags & 512) != 0) {
                    hasher.addWString(r.stringAt(r.nextInt()));
                    double iw = r.nextDouble();
                    double ih = r.nextDouble();
                    hasher.addDouble(iw);
                    hasher.addDouble(ih);
                    maxPad = std::max(maxPad, static_cast<float>(ih) * 0.5f + 4.0f);
                }
                if ((flags & 1024) != 0) {
                    hasher.addWString(r.stringAt(r.nextInt()));
                    double iw = r.nextDouble();
                    double ih = r.nextDouble();
                    hasher.addDouble(iw);
                    hasher.addDouble(ih);
                    maxPad = std::max(maxPad, static_cast<float>(ih) * 0.5f + 4.0f);
                }
            }
            if (!nonEmpty || opacity <= 0.0) break;
            // Op::Text renders with D2D1_DRAW_TEXT_OPTIONS_CLIP, so plain text ink
            // stays within `rect` unless inline/baseline-shifted objects extend it.
            D2D1_RECT_F tightText = maxPad > 4.0f ? expandRect(rect, maxPad) : rect;
            pushIndexed(iStart, dStart, expandRect(rect, maxPad), tightText, hasher);
            break;
        }
        case Op::PushClip: {
            auto spec = readClipSpec(r);
            if (!r.ok) break;
            int32_t parentIdx = activeClips.empty() ? -1 : activeClips.back();
            D2D1_RECT_F worldClip = transformStack.empty() ? spec.rect : transformRect(spec.rect, activeTransform);
            bool parentHasClip = parentIdx >= 0 && clipsOut[static_cast<size_t>(parentIdx)].hasClipBounds;
            D2D1_RECT_F intersected = parentHasClip
                ? intersectRect(clipsOut[static_cast<size_t>(parentIdx)].intersectedRect, worldClip)
                : worldClip;
            FnvHasher clipHash;
            if (parentIdx >= 0) clipHash.addUInt64(clipsOut[static_cast<size_t>(parentIdx)].chainHash);
            clipHash.addInt(spec.kind);
            clipHash.addFloat(spec.rect.left);
            clipHash.addFloat(spec.rect.top);
            clipHash.addFloat(spec.rect.right);
            clipHash.addFloat(spec.rect.bottom);
            if (spec.kind == 1) {
                clipHash.addFloat(spec.tl);
                clipHash.addFloat(spec.tr);
                clipHash.addFloat(spec.br);
                clipHash.addFloat(spec.bl);
            } else if (spec.kind == 3) {
                clipHash.addInt(spec.evenOdd ? 1 : 0);
                clipHash.addUInt32(static_cast<uint32_t>(spec.pathCount));
                if (spec.pathDoubleOffset + spec.pathCount <= cmd.doubles.size()) {
                    for (size_t k = 0; k < spec.pathCount; ++k) {
                        clipHash.addDouble(cmd.doubles[spec.pathDoubleOffset + k]);
                    }
                }
            }
            int32_t nodeIdx = static_cast<int32_t>(clipsOut.size());
            clipsOut.push_back(IndexedClipNode{spec, parentIdx, intersected, clipHash.h, true});
            activeClips.push_back(nodeIdx);
            break;
        }
        case Op::PopClip: {
            if (!activeClips.empty()) activeClips.pop_back();
            break;
        }
        case Op::PushOpacity: {
            ClipSpec spec{};
            spec.kind = 4;
            spec.rect = r.nextRect();
            spec.opacity = static_cast<float>(r.nextDouble());
            if (!r.ok) break;
            int32_t parentIdx = activeClips.empty() ? -1 : activeClips.back();
            bool parentHasClip = parentIdx >= 0 && clipsOut[static_cast<size_t>(parentIdx)].hasClipBounds;
            D2D1_RECT_F intersected = parentHasClip
                ? clipsOut[static_cast<size_t>(parentIdx)].intersectedRect : D2D1_RECT_F{};
            FnvHasher clipHash;
            if (parentIdx >= 0) clipHash.addUInt64(clipsOut[static_cast<size_t>(parentIdx)].chainHash);
            clipHash.addInt(spec.kind);
            clipHash.addFloat(spec.opacity);
            int32_t nodeIdx = static_cast<int32_t>(clipsOut.size());
            clipsOut.push_back(IndexedClipNode{spec, parentIdx, intersected, clipHash.h, parentHasClip});
            activeClips.push_back(nodeIdx);
            break;
        }
        case Op::PopOpacity: {
            if (!activeClips.empty()) activeClips.pop_back();
            break;
        }
        case Op::PushTransform: {
            ClipSpec spec{};
            spec.kind = 5;
            spec.centerX = static_cast<float>(r.nextDouble());
            spec.centerY = static_cast<float>(r.nextDouble());
            spec.scaleX = static_cast<float>(r.nextDouble());
            spec.scaleY = static_cast<float>(r.nextDouble());
            spec.rotation = static_cast<float>(r.nextDouble());
            if (!r.ok) break;
            transformStack.push_back(activeTransform);
            activeTransform = makeLocalTransform2D(spec) * activeTransform;
            int32_t parentIdx = activeClips.empty() ? -1 : activeClips.back();
            bool parentHasClip = parentIdx >= 0 && clipsOut[static_cast<size_t>(parentIdx)].hasClipBounds;
            D2D1_RECT_F intersected = parentHasClip
                ? clipsOut[static_cast<size_t>(parentIdx)].intersectedRect : D2D1_RECT_F{};
            FnvHasher clipHash;
            if (parentIdx >= 0) clipHash.addUInt64(clipsOut[static_cast<size_t>(parentIdx)].chainHash);
            clipHash.addInt(spec.kind);
            clipHash.addFloat(spec.centerX);
            clipHash.addFloat(spec.centerY);
            clipHash.addFloat(spec.scaleX);
            clipHash.addFloat(spec.scaleY);
            clipHash.addFloat(spec.rotation);
            int32_t nodeIdx = static_cast<int32_t>(clipsOut.size());
            clipsOut.push_back(IndexedClipNode{spec, parentIdx, intersected, clipHash.h, parentHasClip});
            activeClips.push_back(nodeIdx);
            break;
        }
        case Op::PopTransform: {
            if (!activeClips.empty()) activeClips.pop_back();
            if (!transformStack.empty()) {
                activeTransform = transformStack.back();
                transformStack.pop_back();
            }
            break;
        }
        default:
            r.ok = false;
            break;
        }
    }
    return out;
}

void replayTileCommands(ID2D1DeviceContext *dc, EncodedDisplayCommands const &cmd,
                        std::vector<IndexedDrawCmd> const &indexed,
                        std::vector<IndexedClipNode> const &clips,
                        std::vector<uint32_t> const &indices, bool isDark) {
    auto &dev = gpu();
    SolidBrushPool brushPool{dc};
    CmdReader r{cmd, &brushPool};
    int32_t currentClipChain = -1;
    std::vector<int32_t> currentChain;
    std::vector<ClipPushState> pushedStates;
    std::vector<int32_t> targetChain;

    auto popDownTo = [&](size_t targetDepth) {
        while (pushedStates.size() > targetDepth) {
            popD2DState(dc, pushedStates.back());
            pushedStates.pop_back();
            currentChain.pop_back();
        }
    };

    for (uint32_t idx : indices) {
        auto const &ic = indexed[idx];
        if (ic.clipChain != currentClipChain) {
            targetChain.clear();
            int32_t cursor = ic.clipChain;
            while (cursor >= 0 && static_cast<size_t>(cursor) < clips.size()) {
                targetChain.push_back(cursor);
                cursor = clips[static_cast<size_t>(cursor)].parent;
            }
            std::reverse(targetChain.begin(), targetChain.end());
            size_t lcp = 0;
            size_t commonLimit = std::min(currentChain.size(), targetChain.size());
            while (lcp < commonLimit && currentChain[lcp] == targetChain[lcp]) {
                ++lcp;
            }
            popDownTo(lcp);
            for (size_t k = lcp; k < targetChain.size(); ++k) {
                int32_t nodeIdx = targetChain[k];
                pushedStates.push_back(pushD2DState(dc, dev, cmd, clips[static_cast<size_t>(nodeIdx)].spec));
                currentChain.push_back(nodeIdx);
            }
            currentClipChain = ic.clipChain;
        }
        r.i = ic.intOffset;
        r.d = ic.doubleOffset;
        r.ok = true;
        replayOneCommand(dc, dev, brushPool, r, isDark, nullptr);
    }
    popDownTo(0);
}

struct TileSlot {
    composition::SpriteVisual visual{nullptr};
    composition::CompositionSurfaceBrush brush{nullptr};
    composition::CompositionDrawingSurface surface{nullptr};
    int32_t pixelW = 0;
    int32_t pixelH = 0;
    int32_t tx = INT32_MIN;
    int32_t ty = INT32_MIN;
    uint32_t deviceGen = 0;
    uint64_t paintedHash = 0;
    std::vector<uint64_t> lastCmdHashes;
    std::vector<D2D1_RECT_F> lastCmdBounds;
    float arrangedX = 0.0f;
    float arrangedY = 0.0f;
    float arrangedW = 0.0f;
    float arrangedH = 0.0f;
    bool singleColX = false;
    bool active = false;
    bool visible = false;
    bool drawnOnce = false;
    std::shared_ptr<std::atomic<uint64_t>> rasterGen = std::make_shared<std::atomic<uint64_t>>(0);
    std::shared_ptr<std::mutex> surfaceMutex = std::make_shared<std::mutex>();
};

bool isDeviceLost(HRESULT hr) {
    return hr == DXGI_ERROR_DEVICE_REMOVED || hr == DXGI_ERROR_DEVICE_RESET || hr == D2DERR_RECREATE_TARGET;
}

// Zero-child XAML host panel that anchors a pure DirectComposition ContainerVisual
// behind all native XAML children (at owner.Children()[0]) with zero XAML layout cost.
struct VisualHostPanel : controls::PanelT<VisualHostPanel> {
    winrt::Windows::Foundation::Size MeasureOverride(winrt::Windows::Foundation::Size) {
        return {0.0f, 0.0f};
    }
    winrt::Windows::Foundation::Size ArrangeOverride(winrt::Windows::Foundation::Size final) {
        return final;
    }
};

// Persistent multithreaded CPU DirectWrite pre-shaping worker pool.
// Avoids D3D11/D2D1 multithreaded device lock contention and extra offscreen ID2D1Bitmap1
// allocations/double-EndDraw flushes by parallelizing pure CPU DirectWrite text shaping
// across worker threads, then painting each dirty tile directly into its CompositionDrawingSurface
// in a single BeginDraw/EndDraw pass.
class TextShapeWorkerPool {
    struct Batch {
        std::vector<TextLayoutKey> keys;
        std::atomic<size_t> nextIndex{0};
        std::atomic<size_t> remaining{0};

        explicit Batch(std::vector<TextLayoutKey> &&k)
            : keys(std::move(k)), remaining(keys.size()) {}
    };

public:
    TextShapeWorkerPool() {
        unsigned hc = std::thread::hardware_concurrency();
        unsigned count = std::clamp(hc >= 4 ? hc / 2 : 2u, 2u, 4u);
        workers_.reserve(count);
        for (unsigned i = 0; i < count; ++i) {
            workers_.emplace_back([this]() { workerLoop(); });
        }
    }

    ~TextShapeWorkerPool() {
        {
            std::lock_guard<std::mutex> lock(mtx_);
            stop_ = true;
            currentBatch_.reset();
        }
        cvStart_.notify_all();
        for (auto &t : workers_) {
            if (t.joinable()) t.join();
        }
    }

    void preShapeBatch(std::vector<TextLayoutKey> &&keys) {
        if (keys.size() < 2) return;
        // Serialize callers so each batch owns its keys via shared_ptr and
        // straggler workers can never dereference a destroyed stack vector or
        // steal indices from a subsequent batch.
        std::lock_guard<std::mutex> callerLock(callerMtx_);
        auto batch = std::make_shared<Batch>(std::move(keys));
        {
            std::lock_guard<std::mutex> lock(mtx_);
            currentBatch_ = batch;
            ++batchEpoch_;
        }
        cvStart_.notify_all();
        std::unique_lock<std::mutex> lock(mtx_);
        cvDone_.wait(lock, [&batch]() { return batch->remaining.load(std::memory_order_acquire) == 0; });
        if (currentBatch_ == batch) {
            currentBatch_.reset();
        }
    }

private:
    void workerLoop() {
        uint64_t seenEpoch = 0;
        for (;;) {
            std::shared_ptr<Batch> batch;
            {
                std::unique_lock<std::mutex> lock(mtx_);
                cvStart_.wait(lock, [this, seenEpoch]() { return stop_ || batchEpoch_ != seenEpoch; });
                if (stop_) return;
                seenEpoch = batchEpoch_;
                batch = currentBatch_;
            }
            if (!batch) continue;
            auto &dev = gpu();
            size_t total = batch->keys.size();
            for (;;) {
                size_t idx = batch->nextIndex.fetch_add(1, std::memory_order_relaxed);
                if (idx >= total) break;
                try {
                    (void)getOrCreateTextLayout(dev, batch->keys[idx]);
                } catch (...) {
                }
                if (batch->remaining.fetch_sub(1, std::memory_order_acq_rel) == 1) {
                    std::lock_guard<std::mutex> lock(mtx_);
                    cvDone_.notify_all();
                }
            }
        }
    }

    std::vector<std::thread> workers_;
    std::mutex callerMtx_;
    std::mutex mtx_;
    std::condition_variable cvStart_;
    std::condition_variable cvDone_;
    bool stop_ = false;
    uint64_t batchEpoch_ = 0;
    std::shared_ptr<Batch> currentBatch_;
};

TextShapeWorkerPool &textShapeWorkerPool() {
    static TextShapeWorkerPool pool;
    return pool;
}

// Scans a batch of indexed commands for uncached DirectWrite TextLayoutKeys and
// dispatches them to the parallel CPU TextShapeWorkerPool before BeginDraw().
void preShapeUncachedTextCommands(
    GpuDevices &dev,
    EncodedDisplayCommands const &commands,
    std::vector<IndexedDrawCmd> const &indexed,
    std::vector<uint32_t> const &indices
) {
    if (indices.size() < 2) return;
    std::vector<TextLayoutKey> candidates;
    candidates.reserve(std::min<size_t>(indices.size(), 64));
    for (uint32_t ci : indices) {
        if (ci >= indexed.size()) continue;
        auto const &cmd = indexed[ci];
        if (cmd.intOffset >= commands.ints.size()) continue;
        if (commands.ints[cmd.intOffset] != static_cast<int32_t>(Op::Text)) continue;
        CmdReader r{commands, nullptr};
        r.i = cmd.intOffset + 1;
        r.d = cmd.doubleOffset;
        D2D1_RECT_F rect{};
        uint32_t defaultColor = 0;
        float opacity = 1.0f;
        TextLayoutKey key;
        if (!parseOpTextPayload(r, dev, rect, defaultColor, opacity, key) || opacity <= 0.0f) continue;
        if (key.defaultFamily.empty()) key.defaultFamily = dev.defaultFamily;
        if (key.vAlign == 0) key.maxHBits = floatBitsNormalized(1000000.0f);
        candidates.push_back(std::move(key));
    }
    if (candidates.size() < 2) return;
    std::vector<TextLayoutKey> uncached;
    {
        std::lock_guard<std::recursive_mutex> lock(dev.cacheMutex);
        auto &store = layoutCacheStore();
        store.syncGeneration(dev.generation);
        uncached.reserve(candidates.size());
        for (auto &k : candidates) {
            if (store.entries.find(k) == store.entries.end()) {
                uncached.push_back(std::move(k));
            }
        }
    }
    if (uncached.size() >= 2) {
        textShapeWorkerPool().preShapeBatch(std::move(uncached));
    }
}

} // namespace

struct DisplayLayer::Impl : std::enable_shared_from_this<DisplayLayer::Impl> {
    EncodedDisplayCommands commands;
    std::vector<IndexedDrawCmd> indexedCommands;
    std::vector<IndexedClipNode> indexedClips;
    std::vector<IndexedDrawCmd> lastPaintedIndexed;
    bool hasPaintedSnapshot = false;

    // DirectComposition visual tree rooted on `visualHost` at owner.Children()[0].
    controls::Panel visualHost{nullptr};
    composition::Compositor compositor{nullptr};
    composition::ContainerVisual rootVisual{nullptr};
    composition::InsetClip rootClip{nullptr};
    composition::SpriteVisual singleVisual{nullptr};
    composition::CompositionSurfaceBrush singleBrush{nullptr};
    composition::CompositionDrawingSurface singleSurface{nullptr};
    bool singleVisualAttached = false;
    bool singleDrawnOnce = false;

    std::vector<TileSlot> tileSlots;

    // Compositor-driven visual properties (offset/clip/opacity/2D transform).
    float visualOffsetX = 0.0f;
    float visualOffsetY = 0.0f;
    bool visualClipEnabled = false;
    float visualClipL = 0.0f, visualClipT = 0.0f, visualClipR = 0.0f, visualClipB = 0.0f;
    float visualOpacity = 1.0f;
    float visualCenterX = 0.0f, visualCenterY = 0.0f;
    float visualScaleX = 1.0f, visualScaleY = 1.0f;
    float visualRotationDeg = 0.0f;

    xaml::FrameworkElement::Loaded_revoker loadedRevoker;
    xaml::FrameworkElement::Unloaded_revoker unloadedRevoker;
    xaml::FrameworkElement::ActualThemeChanged_revoker themeRevoker;
    xaml::XamlRoot::Changed_revoker rootRevoker;
    winrt::weak_ref<xaml::XamlRoot> subscribedRoot;
    media::CompositionTarget::Rendering_revoker renderRevoker;
    int32_t pixelW = 0;
    int32_t pixelH = 0;
    int32_t paintedW = 0;
    int32_t paintedH = 0;
    float lastWidth = 0.0f;
    float lastHeight = 0.0f;
    float tileOriginX = 0.0f;
    float tileOriginY = 0.0f;
    float tileWidth = 0.0f;
    float tileHeight = 0.0f;
    int32_t paintedTileTx0 = 0;
    int32_t paintedTileTx1 = -1;
    int32_t paintedTileTy0 = 0;
    int32_t paintedTileTy1 = -1;
    int32_t paintedTileStepPxX = 0;
    bool paintedTileSingleColX = false;
    bool hasPaintedTileGrid = false;
    float scale = 1.0f;
    uint32_t deviceGen = 0;
    bool lastIsDark = false;
    bool dirty = false;
    bool subscribed = false;
    bool viewportTiled = false;
    bool persistentTileContainer = false;
    bool queued = false;
    bool destroyed = false;

    void revokeAll() {
        destroyed = true;
        queued = false;
        for (auto &slot : tileSlots) {
            if (slot.rasterGen) slot.rasterGen->fetch_add(1, std::memory_order_acq_rel);
        }
        renderRevoker.revoke();
        rootRevoker.revoke();
        subscribedRoot = {};
        loadedRevoker.revoke();
        unloadedRevoker.revoke();
        themeRevoker.revoke();
    }

    void applyRootVisualProps() {
        if (!rootVisual) return;
        rootVisual.Offset({visualOffsetX, visualOffsetY, 0.0f});
        rootVisual.Opacity(visualOpacity);
        if (visualScaleX != 1.0f || visualScaleY != 1.0f || visualRotationDeg != 0.0f) {
            rootVisual.CenterPoint({visualCenterX, visualCenterY, 0.0f});
            rootVisual.Scale({visualScaleX, visualScaleY, 1.0f});
            rootVisual.RotationAngleInDegrees(visualRotationDeg);
        } else {
            rootVisual.Scale({1.0f, 1.0f, 1.0f});
            rootVisual.RotationAngleInDegrees(0.0f);
        }
        if (visualClipEnabled && compositor) {
            if (!rootClip) rootClip = compositor.CreateInsetClip();
            rootClip.LeftInset(visualClipL);
            rootClip.TopInset(visualClipT);
            rootClip.RightInset(visualClipR);
            rootClip.BottomInset(visualClipB);
            rootVisual.Clip(rootClip);
        } else if (rootClip) {
            rootVisual.Clip(nullptr);
            rootClip = nullptr;
        }
    }

    void ensureVisualHostAttached(controls::Panel const &owner) {
        if (!visualHost) {
            visualHost = winrt::make<VisualHostPanel>().as<controls::Panel>();
            visualHost.Tag(winrt::box_value(L"displayVisualHost"));
            visualHost.IsHitTestVisible(false);
            visualHost.UseLayoutRounding(false);
            visualHost.HorizontalAlignment(xaml::HorizontalAlignment::Stretch);
            visualHost.VerticalAlignment(xaml::VerticalAlignment::Stretch);
        }
        uint32_t idx = 0;
        if (!owner.Children().IndexOf(visualHost, idx)) {
            owner.Children().InsertAt(0, visualHost);
        }
        if (!rootVisual) {
            auto hostVisual = hosting::ElementCompositionPreview::GetElementVisual(visualHost);
            compositor = hostVisual.Compositor();
            rootVisual = compositor.CreateContainerVisual();
            hosting::ElementCompositionPreview::SetElementChildVisual(visualHost, rootVisual);
            applyRootVisualProps();
        }
    }

    void subscribeRoot(controls::Panel const &owner) {
        if (destroyed) return;
        auto root = owner.XamlRoot();
        if (!root) return;
        if (subscribedRoot.get() == root && rootRevoker) return;
        subscribedRoot = winrt::make_weak(root);
        auto weak = winrt::make_weak(owner);
        std::weak_ptr<Impl> weakSelf = shared_from_this();
        rootRevoker = root.Changed(winrt::auto_revoke, [weakSelf, weak](xaml::XamlRoot const &sender, auto const &) {
            auto self = weakSelf.lock();
            if (!self || self->destroyed) return;
            float nextScale = static_cast<float>(std::max(1.0, sender.RasterizationScale()));
            if (std::abs(nextScale - self->scale) < 1e-4f) return;
            if (auto strong = weak.get()) {
                if (self->viewportTiled) {
                    if (!self->indexedCommands.empty() && self->tileWidth > 0 && self->tileHeight > 0) {
                        self->dirty = true;
                        for (auto &s : self->tileSlots) s.paintedHash = 0;
                        try { self->paintTiled(strong, false); } catch (...) {}
                    }
                } else if (!self->commands.ints.empty() && self->lastWidth > 0 && self->lastHeight > 0) {
                    self->dirty = true;
                    try { self->paint(strong, self->lastWidth, self->lastHeight, false); } catch (...) {}
                }
            }
        });
    }

    void subscribe(controls::Panel const &owner) {
        if (destroyed) return;
        subscribeRoot(owner);
        if (subscribed) return;
        subscribed = true;
        auto weak = winrt::make_weak(owner);
        std::weak_ptr<Impl> weakSelf = shared_from_this();
        loadedRevoker = owner.Loaded(winrt::auto_revoke, [weakSelf, weak](auto const &, auto const &) {
            auto self = weakSelf.lock();
            if (!self || self->destroyed) return;
            if (auto strong = weak.get()) {
                self->subscribeRoot(strong);
                if (self->viewportTiled) {
                    bool hasAnyActive = false;
                    for (auto const &s : self->tileSlots) {
                        if (s.active && s.surface && s.visible) { hasAnyActive = true; break; }
                    }
                    if ((self->dirty || !hasAnyActive) && !self->indexedCommands.empty()) {
                        try { self->paintTiled(strong, false); } catch (...) {}
                    }
                } else {
                    bool needsPaint = self->dirty || !self->singleSurface || !self->rootVisual;
                    if (needsPaint && !self->commands.ints.empty() && self->lastWidth > 0 && self->lastHeight > 0) {
                        try { self->paint(strong, self->lastWidth, self->lastHeight, false); } catch (...) {}
                    }
                }
            }
        });
        unloadedRevoker = owner.Unloaded(winrt::auto_revoke, [weakSelf](auto const &, auto const &) {
            auto self = weakSelf.lock();
            if (!self || self->destroyed) return;
            self->queued = false;
            self->renderRevoker.revoke();
            self->rootRevoker.revoke();
            self->subscribedRoot = {};
        });
        themeRevoker = owner.ActualThemeChanged(winrt::auto_revoke, [weakSelf, weak](auto const &, auto const &) {
            auto self = weakSelf.lock();
            if (!self || self->destroyed) return;
            if (auto strong = weak.get()) {
                if (self->viewportTiled) {
                    if (!self->indexedCommands.empty() && self->tileWidth > 0 && self->tileHeight > 0) {
                        self->dirty = true;
                        for (auto &s : self->tileSlots) s.paintedHash = 0;
                        try { self->paintTiled(strong, false); } catch (...) {}
                    }
                } else if (!self->commands.ints.empty() && self->lastWidth > 0 && self->lastHeight > 0) {
                    self->dirty = true;
                    try { self->paint(strong, self->lastWidth, self->lastHeight, false); } catch (...) {}
                }
            }
        });
    }

    void schedulePaint(controls::Panel const &owner) {
        if (destroyed) return;
        subscribe(owner);
        if (queued || renderRevoker) return;
        auto weak = winrt::make_weak(owner);
        std::weak_ptr<Impl> weakSelf = shared_from_this();
        bool needsImmediatePaint = commands.ints.empty() || viewportTiled || !singleSurface || !rootVisual;
        if (needsImmediatePaint) {
            if (auto dq = owner.DispatcherQueue()) {
                queued = true;
                bool enqueued = dq.TryEnqueue(
                    winrt::Microsoft::UI::Dispatching::DispatcherQueuePriority::High,
                    [weakSelf, weak]() {
                        auto self = weakSelf.lock();
                        if (!self || self->destroyed) return;
                        self->queued = false;
                        if (auto strong = weak.get()) {
                            if (self->viewportTiled) {
                                try { self->paintTiled(strong, false); } catch (...) {}
                            } else if (self->commands.ints.empty() || (self->lastWidth > 0 && self->lastHeight > 0)) {
                                try { self->paint(strong, self->lastWidth, self->lastHeight, false); } catch (...) {}
                            }
                        }
                    });
                if (enqueued) return;
                queued = false;
            }
        }
        renderRevoker = media::CompositionTarget::Rendering(winrt::auto_revoke, [weakSelf, weak](auto const &, auto const &) {
            auto self = weakSelf.lock();
            if (!self || self->destroyed) return;
            self->renderRevoker.revoke();
            if (auto strong = weak.get()) {
                if (self->viewportTiled) {
                    try { self->paintTiled(strong, false); } catch (...) {}
                } else if (self->commands.ints.empty() || (self->lastWidth > 0 && self->lastHeight > 0)) {
                    try { self->paint(strong, self->lastWidth, self->lastHeight, false); } catch (...) {}
                }
            }
        });
    }

    void collapseAllTiles() {
        for (auto &slot : tileSlots) {
            if (slot.rasterGen) slot.rasterGen->fetch_add(1, std::memory_order_acq_rel);
            slot.active = false;
            slot.arrangedW = 0.0f;
            slot.arrangedH = 0.0f;
            if (slot.visible && slot.visual) {
                slot.visual.IsVisible(false);
                slot.visible = false;
            }
        }
    }

    void hideSingleVisual() {
        if (singleVisual) {
            singleVisual.IsVisible(false);
        }
        singleSurface = nullptr;
        singleBrush = nullptr;
        singleDrawnOnce = false;
        pixelW = pixelH = 0;
        paintedW = paintedH = 0;
        hasPaintedSnapshot = false;
        lastPaintedIndexed.clear();
    }

    void releaseAllTiles() {
        collapseAllTiles();
        if (rootVisual) {
            for (auto &slot : tileSlots) {
                if (slot.visual) {
                    try { rootVisual.Children().Remove(slot.visual); } catch (...) {}
                }
            }
        }
        tileSlots.clear();
    }

    void detachVisualHost(controls::Panel const &owner) {
        releaseAllTiles();
        hideSingleVisual();
        if (rootVisual && singleVisual && singleVisualAttached) {
            try { rootVisual.Children().Remove(singleVisual); } catch (...) {}
        }
        singleVisual = nullptr;
        singleVisualAttached = false;
        if (visualHost) {
            try { hosting::ElementCompositionPreview::SetElementChildVisual(visualHost, nullptr); } catch (...) {}
            uint32_t idx = 0;
            if (owner.Children().IndexOf(visualHost, idx)) {
                owner.Children().RemoveAt(idx);
            }
            visualHost = nullptr;
        }
        rootClip = nullptr;
        rootVisual = nullptr;
        compositor = nullptr;
    }

    TileSlot makeEmptyTileSlot() {
        TileSlot fresh;
        fresh.visual = compositor.CreateSpriteVisual();
        fresh.visual.IsVisible(false);
        fresh.visible = false;
        rootVisual.Children().InsertAtTop(fresh.visual);
        return fresh;
    }

    bool paintTiled(controls::Panel const &owner, bool insideOwnerArrange) {
        double perfStart = perfCounters.enabled ? perfNowMs() : 0.0;
        struct PerfGuard {
            double start;
            ~PerfGuard() { if (perfCounters.enabled) perfCounters.displayPaintTiledMs += perfNowMs() - start; }
        } perfGuard{perfStart};

        if (singleVisual && singleSurface) {
            hideSingleVisual();
        }
        if (!visualHost || !rootVisual) {
            if (insideOwnerArrange) {
                dirty = true;
                return false;
            }
            ensureVisualHostAttached(owner);
        } else if (!insideOwnerArrange) {
            uint32_t idx = 0;
            if (!owner.Children().IndexOf(visualHost, idx)) {
                owner.Children().InsertAt(0, visualHost);
            }
        }
        if (!rootVisual || !compositor) {
            dirty = true;
            return false;
        }

        if (indexedCommands.empty() || !std::isfinite(tileWidth) || !std::isfinite(tileHeight)
            || !std::isfinite(tileOriginX) || !std::isfinite(tileOriginY)
            || tileWidth <= 0.0f || tileHeight <= 0.0f) {
            renderRevoker.revoke();
            collapseAllTiles();
            queued = false;
            dirty = false;
            return true;
        }

        subscribe(owner);
        auto root = owner.XamlRoot();
        if (!root) {
            dirty = true;
            return false;
        }

        auto &dev = gpu();
        auto compGraphics = dev.ensureCompGraphics(compositor);
        if (!compGraphics) {
            dirty = true;
            return false;
        }

        bool isDark = owner.ActualTheme() == xaml::ElementTheme::Dark;
        float nextScale = static_cast<float>(std::max(1.0, root.RasterizationScale()));
        uint32_t scaleBits = 0;
        std::memcpy(&scaleBits, &nextScale, sizeof(scaleBits));

        const float baseStepY = 512.0f;
        const int32_t stepPxY = std::clamp(static_cast<int32_t>(std::lround(baseStepY * nextScale)), 512, 1024);
        const float rightDip = std::max(0.0f, tileOriginX + tileWidth);
        const int32_t rightPx = static_cast<int32_t>(std::ceil(rightDip * nextScale));
        const bool singleColX = (tileOriginX >= 0.0f && rightPx > 0 && rightPx <= 4096);
        const int32_t stepPxX = singleColX
            ? rightPx
            : std::clamp(static_cast<int32_t>(std::lround(512.0f * nextScale)), 256, 2048);

        int32_t tx0 = singleColX
            ? 0
            : static_cast<int32_t>(std::floor((tileOriginX * nextScale) / static_cast<float>(stepPxX)));
        int32_t tx1 = singleColX
            ? 0
            : static_cast<int32_t>(std::floor(
                std::max(tileOriginX * nextScale, (tileOriginX + tileWidth) * nextScale - 0.5f)
                / static_cast<float>(stepPxX)));
        int32_t ty0 = static_cast<int32_t>(std::floor((tileOriginY * nextScale) / static_cast<float>(stepPxY)));
        int32_t ty1 = static_cast<int32_t>(std::floor(
            std::max(tileOriginY * nextScale, (tileOriginY + tileHeight) * nextScale - 0.5f)
            / static_cast<float>(stepPxY)));

        if (tx1 - tx0 >= 32) tx1 = tx0 + 31;
        if (ty1 - ty0 >= 32) ty1 = ty0 + 31;

        struct NeededTile {
            int32_t tx = 0;
            int32_t ty = 0;
            int32_t cellPxW = 0;
            int32_t cellPxH = 0;
            float originX = 0.0f;
            float originY = 0.0f;
            float cellDipW = 0.0f;
            float cellDipH = 0.0f;
            uint64_t hash = 0;
            std::vector<uint32_t> cmdIndices;
            int32_t assignedSlot = -1;
        };

        std::vector<NeededTile> needed;
        const int32_t numRows = std::min(32, ty1 - ty0 + 1);
        const int32_t numCols = std::min(32, tx1 - tx0 + 1);
        needed.reserve(static_cast<size_t>(std::max(1, numRows * numCols)));
        const uint32_t cmdCount = static_cast<uint32_t>(indexedCommands.size());

        const int32_t gridCount = std::max(1, numRows * numCols);
        std::vector<std::vector<uint32_t>> tileCmdBins(static_cast<size_t>(gridCount));
        const float invStepDipX = nextScale / static_cast<float>(stepPxX);
        const float invStepDipY = nextScale / static_cast<float>(stepPxY);
        const int32_t maxTy = ty0 + numRows - 1;
        const int32_t maxTx = tx0 + numCols - 1;

        for (uint32_t ci = 0; ci < cmdCount; ++ci) {
            auto const &b = indexedCommands[ci].bounds;
            if (b.right <= b.left || b.bottom <= b.top) continue;
            int32_t cty0 = std::max(ty0, static_cast<int32_t>(std::floor(b.top * invStepDipY)));
            int32_t cty1 = std::min(maxTy, static_cast<int32_t>(std::floor(b.bottom * invStepDipY)));
            if (cty0 > cty1) continue;
            int32_t ctx0 = singleColX ? 0 : std::max(tx0, static_cast<int32_t>(std::floor(b.left * invStepDipX)));
            int32_t ctx1 = singleColX ? 0 : std::min(maxTx, static_cast<int32_t>(std::floor(b.right * invStepDipX)));
            if (ctx0 > ctx1) continue;
            for (int32_t ty = cty0; ty <= cty1; ++ty) {
                float cellOriginY = static_cast<float>(ty * stepPxY) / nextScale;
                float cellBottom = cellOriginY + static_cast<float>(stepPxY) / nextScale;
                if (!(b.bottom > cellOriginY && b.top < cellBottom)) continue;
                size_t rowBase = static_cast<size_t>((ty - ty0) * numCols);
                for (int32_t tx = ctx0; tx <= ctx1; ++tx) {
                    float cellOriginX = singleColX ? 0.0f : static_cast<float>(tx * stepPxX) / nextScale;
                    float cellRight = cellOriginX + static_cast<float>(stepPxX) / nextScale;
                    if (b.right > cellOriginX && b.left < cellRight) {
                        tileCmdBins[rowBase + static_cast<size_t>(tx - tx0)].push_back(ci);
                    }
                }
            }
        }

        for (int32_t ty = ty0; ty <= maxTy && needed.size() < 48; ++ty) {
            float cellOriginY = static_cast<float>(ty * stepPxY) / nextScale;
            float cellDipH = static_cast<float>(stepPxY) / nextScale;
            size_t rowBase = static_cast<size_t>((ty - ty0) * numCols);
            for (int32_t tx = tx0; tx <= maxTx && needed.size() < 48; ++tx) {
                auto &bin = tileCmdBins[rowBase + static_cast<size_t>(tx - tx0)];
                if (bin.empty()) continue;

                float cellOriginX = singleColX ? 0.0f : static_cast<float>(tx * stepPxX) / nextScale;
                float cellDipW = static_cast<float>(stepPxX) / nextScale;

                NeededTile nt;
                nt.tx = tx;
                nt.ty = ty;
                nt.cellPxW = stepPxX;
                nt.cellPxH = stepPxY;
                nt.originX = cellOriginX;
                nt.originY = cellOriginY;
                nt.cellDipW = cellDipW;
                nt.cellDipH = cellDipH;

                FnvHasher cellHasher;
                for (uint32_t ci : bin) {
                    cellHasher.addUInt64(indexedCommands[ci].hash);
                }
                nt.cmdIndices = std::move(bin);

                cellHasher.addInt(tx);
                cellHasher.addInt(ty);
                cellHasher.addInt(singleColX ? 1 : 0);
                cellHasher.addInt(stepPxX);
                cellHasher.addInt(stepPxY);
                cellHasher.addUInt32(scaleBits);
                cellHasher.addInt(isDark ? 1 : 0);
                nt.hash = cellHasher.h == 0 ? 1 : cellHasher.h;
                needed.push_back(std::move(nt));
            }
        }

        if (needed.empty()) {
            // The window can move into a region whose lazy rows are not in the
            // display list yet. Keep the last painted tiles in document space
            // so the compositor can still slide that content; collapsing here
            // blanks the whole viewport until the incoming rows commit.
            bool showing = hasPaintedTileGrid;
            if (!showing) {
                for (auto const &slot : tileSlots) {
                    if (slot.visible && slot.drawnOnce) { showing = true; break; }
                }
            }
            if (showing && !indexedCommands.empty()) {
                dirty = true;
                return false;
            }
            collapseAllTiles();
            dirty = false;
            return true;
        }

        std::vector<bool> slotUsed(tileSlots.size(), false);

        // Pass 1: Keep stationary grid strips on their existing TileSlot.
        for (auto &nt : needed) {
            for (size_t s = 0; s < tileSlots.size(); ++s) {
                if (slotUsed[s]) continue;
                auto const &slot = tileSlots[s];
                if (slot.tx == nt.tx && slot.ty == nt.ty && slot.singleColX == singleColX && slot.surface) {
                    nt.assignedSlot = static_cast<int32_t>(s);
                    slotUsed[s] = true;
                    break;
                }
            }
        }

        bool anyFailed = false;

        // Pass 2: Recycle evicted/idle slots or create a new DirectComposition SpriteVisual
        // (pure DirectComposition, legal even inside XAML ArrangeOverride!).
        for (auto &nt : needed) {
            if (nt.assignedSlot >= 0) continue;
            int32_t bestCompat = -1;
            int32_t bestAny = -1;
            int32_t bestOnscreen = -1;
            for (size_t s = 0; s < tileSlots.size(); ++s) {
                if (slotUsed[s]) continue;
                auto const &slot = tileSlots[s];
                const float slotRight = slot.arrangedX + slot.arrangedW;
                const float slotBottom = slot.arrangedY + slot.arrangedH;
                const bool onscreen = slot.drawnOnce && slot.visible
                    && slot.arrangedW > 0.0f && slot.arrangedH > 0.0f
                    && slot.arrangedX < tileOriginX + tileWidth && slotRight > tileOriginX
                    && slot.arrangedY < tileOriginY + tileHeight && slotBottom > tileOriginY;
                // Keep a painted tile the viewport still shows until a later
                // pass can hide it. Recycle offscreen slots first.
                if (onscreen) {
                    if (bestOnscreen < 0) bestOnscreen = static_cast<int32_t>(s);
                    continue;
                }
                if (bestAny < 0) bestAny = static_cast<int32_t>(s);
                if (slot.surface && slot.deviceGen == dev.generation
                    && nt.cellPxW <= slot.pixelW && nt.cellPxH == slot.pixelH
                    && nt.cellPxW * 2 >= slot.pixelW) {
                    bestCompat = static_cast<int32_t>(s);
                    break;
                }
            }
            if (bestCompat < 0 && bestAny < 0) bestAny = bestOnscreen;
            int32_t chosen = bestCompat >= 0 ? bestCompat : bestAny;
            if (chosen >= 0) {
                nt.assignedSlot = chosen;
                slotUsed[static_cast<size_t>(chosen)] = true;
            } else {
                TileSlot fresh = makeEmptyTileSlot();
                nt.assignedSlot = static_cast<int32_t>(tileSlots.size());
                tileSlots.push_back(std::move(fresh));
                slotUsed.push_back(true);
            }
        }

        float invScale = 1.0f / nextScale;
        const int32_t bucket = 256;

        // Parallel CPU DirectWrite pre-shaping across all dirty tiles before entering D2D BeginDraw.
        {
            std::vector<uint32_t> dirtyTextCmds;
            for (size_t ni = 0; ni < needed.size(); ++ni) {
                auto const &nt = needed[ni];
                if (nt.assignedSlot < 0) continue;
                auto const &slot = tileSlots[static_cast<size_t>(nt.assignedSlot)];
                bool alreadyClean = slot.surface && slot.brush && slot.drawnOnce
                    && slot.deviceGen == dev.generation
                    && slot.tx == nt.tx && slot.ty == nt.ty && slot.singleColX == singleColX
                    && slot.paintedHash == nt.hash;
                if (!alreadyClean) {
                    dirtyTextCmds.insert(dirtyTextCmds.end(), nt.cmdIndices.begin(), nt.cmdIndices.end());
                }
            }
            if (dirtyTextCmds.size() >= 2) {
                preShapeUncachedTextCommands(dev, commands, indexedCommands, dirtyTextCmds);
            }
        }

        double tileBatchStartMs = perfNowMs();
        constexpr double overscanBudgetMs = 10.0;
        bool deferredOverscan = false;
        const float coreMarginY = tileHeight > 1024.0f ? 256.0f : 0.0f;
        const float coreTopY = tileOriginY + coreMarginY;
        const float coreBotY = tileOriginY + tileHeight - coreMarginY;

        for (size_t ni = 0; ni < needed.size(); ++ni) {
            auto const &nt = needed[ni];
            if (nt.assignedSlot < 0) continue;
            auto &slot = tileSlots[static_cast<size_t>(nt.assignedSlot)];
            int32_t exactH = std::clamp(nt.cellPxH, 1, 4096);
            bool reuseSurface = slot.surface && slot.deviceGen == dev.generation
                && nt.cellPxW <= slot.pixelW && exactH == slot.pixelH
                && nt.cellPxW * 2 >= slot.pixelW;
            int32_t allocW = reuseSurface
                ? slot.pixelW
                : std::clamp((nt.cellPxW + bucket - 1) / bucket * bucket, bucket, 4096);
            int32_t allocH = exactH;

            bool clean = slot.surface && slot.brush && slot.drawnOnce
                && slot.deviceGen == dev.generation
                && slot.pixelW == allocW && slot.pixelH == allocH
                && slot.tx == nt.tx && slot.ty == nt.ty && slot.singleColX == singleColX
                && slot.paintedHash == nt.hash;

            // Core visible viewport tiles are ALWAYS painted synchronously (zero white seams);
            // outer overscan tiles exceeding the frame budget defer to the next idle frame.
            bool inCoreViewport = (nt.originY + nt.cellDipH > coreTopY) && (nt.originY < coreBotY);
            if (!clean && !inCoreViewport && (perfNowMs() - tileBatchStartMs) > overscanBudgetMs) {
                deferredOverscan = true;
                continue;
            }

            if (!clean) {
                // Sub-tile dirty-rect incremental repaint when a stationary tile only changed 1-2 commands.
                bool useTilePartial = false;
                RECT tilePartialRect{0, 0, std::clamp(nt.cellPxW, 1, allocW), std::clamp(nt.cellPxH, 1, allocH)};
                std::vector<uint32_t> partialTileCmds;
                bool canTryTilePartial = reuseSurface && slot.drawnOnce
                    && slot.tx == nt.tx && slot.ty == nt.ty && slot.singleColX == singleColX
                    && scale == nextScale && lastIsDark == isDark
                    && !slot.lastCmdHashes.empty() && nt.cellPxW > 64 && nt.cellPxH > 64;
                if (canTryTilePartial) {
                    size_t prevN = slot.lastCmdHashes.size();
                    size_t curN = nt.cmdIndices.size();
                    size_t prefix = 0;
                    size_t minN = std::min(prevN, curN);
                    while (prefix < minN && slot.lastCmdHashes[prefix] == indexedCommands[nt.cmdIndices[prefix]].hash) {
                        ++prefix;
                    }
                    size_t prevEnd = prevN;
                    size_t curEnd = curN;
                    while (prevEnd > prefix && curEnd > prefix
                           && slot.lastCmdHashes[prevEnd - 1] == indexedCommands[nt.cmdIndices[curEnd - 1]].hash) {
                        --prevEnd;
                        --curEnd;
                    }
                    float dL = 1e9f, dT = 1e9f, dR = -1e9f, dB = -1e9f;
                    auto incl = [&](D2D1_RECT_F const &b) {
                        if (b.right <= b.left || b.bottom <= b.top) return;
                        dL = std::min(dL, b.left - nt.originX);
                        dT = std::min(dT, b.top - nt.originY);
                        dR = std::max(dR, b.right - nt.originX);
                        dB = std::max(dB, b.bottom - nt.originY);
                    };
                    for (size_t k = prefix; k < prevEnd; ++k) incl(slot.lastCmdBounds[k]);
                    for (size_t k = prefix; k < curEnd; ++k) incl(indexedCommands[nt.cmdIndices[k]].bounds);
                    int32_t drawW = std::clamp(nt.cellPxW, 1, allocW);
                    int32_t drawH = std::clamp(nt.cellPxH, 1, allocH);
                    if (dR > dL && dB > dT) {
                        int32_t x0 = std::clamp(static_cast<int32_t>(std::floor(dL * nextScale)) - 1, 0, drawW);
                        int32_t y0 = std::clamp(static_cast<int32_t>(std::floor(dT * nextScale)) - 1, 0, drawH);
                        int32_t x1 = std::clamp(static_cast<int32_t>(std::ceil(dR * nextScale)) + 1, 0, drawW);
                        int32_t y1 = std::clamp(static_cast<int32_t>(std::ceil(dB * nextScale)) + 1, 0, drawH);
                        int64_t dirtyArea = static_cast<int64_t>(std::max(0, x1 - x0)) * static_cast<int64_t>(std::max(0, y1 - y0));
                        int64_t fullArea = static_cast<int64_t>(drawW) * static_cast<int64_t>(drawH);
                        if (dirtyArea > 0 && dirtyArea * 4 < fullArea * 3) {
                            useTilePartial = true;
                            tilePartialRect = RECT{x0, y0, x1, y1};
                            float cL = nt.originX + static_cast<float>(x0) / nextScale;
                            float cT = nt.originY + static_cast<float>(y0) / nextScale;
                            float cR = nt.originX + static_cast<float>(x1) / nextScale;
                            float cB = nt.originY + static_cast<float>(y1) / nextScale;
                            partialTileCmds.reserve(curN);
                            for (uint32_t ci : nt.cmdIndices) {
                                auto const &b = indexedCommands[ci].bounds;
                                if (b.right > cL && b.left < cR && b.bottom > cT && b.top < cB) {
                                    partialTileCmds.push_back(ci);
                                }
                            }
                        }
                    }
                }

                bool paintedTile = false;
                for (int attempt = 0; attempt < 2; ++attempt) {
                    compGraphics = dev.ensureCompGraphics(compositor);
                    if (!compGraphics) break;
                    bool fullRedraw = false;
                    if (!slot.surface || slot.deviceGen != dev.generation) {
                        slot.rasterGen->fetch_add(1, std::memory_order_acq_rel);
                        slot.surface = compGraphics.CreateDrawingSurface2(
                            winrt::Windows::Graphics::SizeInt32{allocW, allocH},
                            directx::DirectXPixelFormat::B8G8R8A8UIntNormalized,
                            directx::DirectXAlphaMode::Premultiplied);
                        slot.drawnOnce = false;
                        fullRedraw = true;
                        useTilePartial = false;
                        if (!slot.brush) {
                            slot.brush = compositor.CreateSurfaceBrush(slot.surface);
                            slot.brush.Stretch(composition::CompositionStretch::None);
                            slot.brush.HorizontalAlignmentRatio(0.0f);
                            slot.brush.VerticalAlignmentRatio(0.0f);
                            slot.visual.Brush(slot.brush);
                        } else {
                            slot.brush.Surface(slot.surface);
                        }
                    } else if (slot.pixelW != allocW || slot.pixelH != allocH) {
                        slot.rasterGen->fetch_add(1, std::memory_order_acq_rel);
                        std::lock_guard<std::mutex> surfLock(*slot.surfaceMutex);
                        auto interop = slot.surface.as<ICompDrawingSurfaceInterop>();
                        HRESULT hr = interop->Resize(SIZE{allocW, allocH});
                        if (isDeviceLost(hr)) { dev.d2dDevice = nullptr; slot.surface = nullptr; continue; }
                        if (FAILED(hr)) { slot.surface = nullptr; continue; }
                        slot.drawnOnce = false;
                        fullRedraw = true;
                        useTilePartial = false;
                    }

                    int32_t drawW = std::clamp(nt.cellPxW, 1, allocW);
                    int32_t drawH = std::clamp(nt.cellPxH, 1, allocH);
                    RECT update = useTilePartial ? tilePartialRect : RECT{0, 0, drawW, drawH};
                    RECT const *updatePtr = (fullRedraw || !slot.drawnOnce) ? nullptr : &update;

                    // CompositionGraphicsDevice allows only one active BeginDraw at a time and is
                    // dispatcher-bound in WinAppSDK. CPU DirectWrite shaping already ran in parallel
                    // via TextShapeWorkerPool above, so synchronous BeginDraw/EndDraw here guarantees
                    // zero dropped tiles, zero blank flashes, and zero truncated text on fast scroll.
                    slot.rasterGen->fetch_add(1, std::memory_order_acq_rel);
                    std::lock_guard<std::mutex> surfLock(*slot.surfaceMutex);
                    auto interop = slot.surface.as<ICompDrawingSurfaceInterop>();
                    winrt::com_ptr<ID2D1DeviceContext> dc;
                    POINT offset{0, 0};
                    double bd0 = perfCounters.enabled ? perfNowMs() : 0.0;
                    HRESULT hr = interop->BeginDraw(updatePtr, __uuidof(ID2D1DeviceContext), dc.put_void(), &offset);
                    if (isDeviceLost(hr)) { dev.d2dDevice = nullptr; slot.surface = nullptr; continue; }
                    if (FAILED(hr)) break;

                    dc->SetDpi(96.0f * nextScale, 96.0f * nextScale);
                    dc->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
                    if (dev.renderingParams) dc->SetTextRenderingParams(dev.renderingParams.get());
                    if (useTilePartial && updatePtr != nullptr) {
                        dc->SetTransform(D2D1::Matrix3x2F::Translation(
                            static_cast<float>(offset.x - update.left) / nextScale - nt.originX,
                            static_cast<float>(offset.y - update.top) / nextScale - nt.originY));
                        dc->Clear(D2D1::ColorF(0, 0, 0, 0));
                        replayTileCommands(dc.get(), commands, indexedCommands, indexedClips, partialTileCmds, isDark);
                    } else {
                        dc->SetTransform(D2D1::Matrix3x2F::Translation(offset.x / nextScale - nt.originX,
                                                                       offset.y / nextScale - nt.originY));
                        dc->Clear(D2D1::ColorF(0, 0, 0, 0));
                        replayTileCommands(dc.get(), commands, indexedCommands, indexedClips, nt.cmdIndices, isDark);
                    }
                    dc = nullptr;
                    hr = interop->EndDraw();
                    if (perfCounters.enabled) {
                        perfCounters.displayBeginEndMs += perfNowMs() - bd0;
                        perfCounters.tilePaintCount += 1.0;
                    }
                    if (isDeviceLost(hr)) { dev.d2dDevice = nullptr; slot.surface = nullptr; continue; }
                    if (FAILED(hr)) break;

                    slot.pixelW = allocW;
                    slot.pixelH = allocH;
                    slot.deviceGen = dev.generation;
                    slot.tx = nt.tx;
                    slot.ty = nt.ty;
                    slot.singleColX = singleColX;
                    slot.paintedHash = nt.hash;
                    slot.lastCmdHashes.resize(nt.cmdIndices.size());
                    slot.lastCmdBounds.resize(nt.cmdIndices.size());
                    for (size_t k = 0; k < nt.cmdIndices.size(); ++k) {
                        slot.lastCmdHashes[k] = indexedCommands[nt.cmdIndices[k]].hash;
                        slot.lastCmdBounds[k] = indexedCommands[nt.cmdIndices[k]].bounds;
                    }
                    slot.drawnOnce = true;
                    paintedTile = true;
                    break;
                }
                if (!paintedTile) {
                    anyFailed = true;
                    continue;
                }
            }

            if (slot.brush) {
                slot.brush.Scale({invScale, invScale});
            }
            slot.active = true;
            float nextW = nt.cellDipW;
            float nextH = nt.cellDipH;
            if (slot.arrangedX != nt.originX || slot.arrangedY != nt.originY) {
                slot.arrangedX = nt.originX;
                slot.arrangedY = nt.originY;
                slot.visual.Offset({nt.originX, nt.originY, 0.0f});
            }
            if (slot.arrangedW != nextW || slot.arrangedH != nextH) {
                slot.arrangedW = nextW;
                slot.arrangedH = nextH;
                slot.visual.Size({nextW, nextH});
            }
            if (!slot.visible) {
                slot.visual.IsVisible(true);
                slot.visible = true;
            }
        }

        // Hide a tile only after the replacement grid has painted. A partial
        // lazy window must not erase document tiles the compositor is still
        // sliding through the viewport.
        if (!anyFailed) {
            size_t idleCount = 0;
            for (size_t s = 0; s < tileSlots.size(); ++s) {
                if (slotUsed[s]) continue;
                auto &slot = tileSlots[s];
                bool coveredByNeeded = false;
                for (auto const &nt : needed) {
                    if (nt.tx == slot.tx && nt.ty == slot.ty && slot.singleColX == singleColX) {
                        coveredByNeeded = true;
                        break;
                    }
                }
                const float slotRight = slot.arrangedX + slot.arrangedW;
                const float slotBottom = slot.arrangedY + slot.arrangedH;
                const bool intersectsWindow = slot.arrangedW > 0.0f && slot.arrangedH > 0.0f
                    && slot.arrangedX < tileOriginX + tileWidth && slotRight > tileOriginX
                    && slot.arrangedY < tileOriginY + tileHeight && slotBottom > tileOriginY;
                if (!coveredByNeeded && slot.drawnOnce && slot.visible && intersectsWindow) {
                    continue;
                }
                slot.active = false;
                slot.arrangedW = 0.0f;
                slot.arrangedH = 0.0f;
                if (slot.visible && slot.visual) {
                    slot.visual.IsVisible(false);
                    slot.visible = false;
                }
                ++idleCount;
                if (idleCount > 16) {
                    slot.rasterGen->fetch_add(1, std::memory_order_acq_rel);
                    if (slot.visual) slot.visual.Brush(nullptr);
                    slot.brush = nullptr;
                    slot.surface = nullptr;
                    slot.pixelW = slot.pixelH = 0;
                    slot.paintedHash = 0;
                    slot.drawnOnce = false;
                }
            }
        }

        scale = nextScale;
        lastIsDark = isDark;
        dirty = anyFailed || deferredOverscan;
        if (!dirty) {
            paintedTileTx0 = tx0;
            paintedTileTx1 = tx1;
            paintedTileTy0 = ty0;
            paintedTileTy1 = ty1;
            paintedTileStepPxX = stepPxX;
            paintedTileSingleColX = singleColX;
            hasPaintedTileGrid = true;
        } else {
            hasPaintedTileGrid = false;
        }
        if (deferredOverscan) {
            schedulePaint(owner);
        }
        return !anyFailed;
    }

    void paint(controls::Panel const &owner, float width, float height, bool insideOwnerArrange = false) {
        if (viewportTiled) {
            paintTiled(owner, insideOwnerArrange);
            return;
        }
        double perfStart = perfCounters.enabled ? perfNowMs() : 0.0;
        struct PerfGuard {
            double start;
            ~PerfGuard() { if (perfCounters.enabled) perfCounters.displayPaintMs += perfNowMs() - start; }
        } perfGuard{perfStart};

        if (!tileSlots.empty() && !persistentTileContainer) {
            releaseAllTiles();
        }
        float paintW = width;
        float paintH = height;
        if (commands.ints.empty() || !std::isfinite(paintW) || !std::isfinite(paintH)
            || paintW <= 0 || paintH <= 0) {
            renderRevoker.revoke();
            hideSingleVisual();
            queued = false;
            dirty = false;
            return;
        }
        lastWidth = width;
        lastHeight = height;
        subscribe(owner);

        if (!visualHost || !rootVisual) {
            if (insideOwnerArrange) {
                dirty = true;
                schedulePaint(owner);
                return;
            }
            ensureVisualHostAttached(owner);
        } else if (!insideOwnerArrange) {
            uint32_t idx = 0;
            if (!owner.Children().IndexOf(visualHost, idx)) {
                owner.Children().InsertAt(0, visualHost);
            }
        }

        auto root = owner.XamlRoot();
        if (!root || !rootVisual || !compositor) {
            dirty = true;
            return;
        }

        auto &dev = gpu();
        auto compGraphics = dev.ensureCompGraphics(compositor);
        if (!compGraphics) {
            dirty = true;
            return;
        }

        bool isDark = owner.ActualTheme() == xaml::ElementTheme::Dark;
        float nextScale = static_cast<float>(std::max(1.0, root.RasterizationScale()));
        float invScale = 1.0f / nextScale;
        int32_t nextW = std::clamp(static_cast<int32_t>(std::ceil(paintW * nextScale)), 1, 4096);
        int32_t nextH = std::clamp(static_cast<int32_t>(std::ceil(paintH * nextScale)), 1, 4096);
        const int32_t bucket = (nextW > 512 || nextH > 512) ? 256 : 64;
        bool reuseSurface = singleSurface && singleDrawnOnce && deviceGen == dev.generation
            && nextW <= pixelW && nextH <= pixelH
            && nextW * 2 >= pixelW && nextH * 2 >= pixelH;
        int32_t allocW = reuseSurface
            ? pixelW
            : std::clamp((nextW + bucket - 1) / bucket * bucket, bucket, 4096);
        int32_t allocH = reuseSurface
            ? pixelH
            : std::clamp((nextH + bucket - 1) / bucket * bucket, bucket, 4096);

        if (!dirty && singleSurface && singleVisual && singleDrawnOnce
            && pixelW == allocW && pixelH == allocH
            && paintedW == nextW && paintedH == nextH && scale == nextScale
            && deviceGen == dev.generation && isDark == lastIsDark) {
            singleBrush.Scale({invScale, invScale});
            singleVisual.Size({paintW, paintH});
            singleVisual.IsVisible(true);
            return;
        }

        std::vector<IndexedClipNode> curClips;
        std::vector<IndexedDrawCmd> curIndexed = buildIndexedCommands(commands, curClips);
        bool usePartialDirty = false;
        RECT partialRect{0, 0, nextW, nextH};
        std::vector<uint32_t> partialCmdIndices;

        bool canTryPartial = reuseSurface && hasPaintedSnapshot
            && singleVisual && singleBrush && singleDrawnOnce
            && paintedW == nextW && paintedH == nextH
            && scale == nextScale && lastIsDark == isDark
            && nextW > 64 && nextH > 64;
        if (canTryPartial) {
            size_t prevN = lastPaintedIndexed.size();
            size_t curN = curIndexed.size();
            size_t prefix = 0;
            size_t minN = std::min(prevN, curN);
            while (prefix < minN && lastPaintedIndexed[prefix].hash == curIndexed[prefix].hash) {
                ++prefix;
            }
            size_t prevEnd = prevN;
            size_t curEnd = curN;
            while (prevEnd > prefix && curEnd > prefix
                   && lastPaintedIndexed[prevEnd - 1].hash == curIndexed[curEnd - 1].hash) {
                --prevEnd;
                --curEnd;
            }
            float dLeft = 1e9f, dTop = 1e9f, dRight = -1e9f, dBottom = -1e9f;
            auto includeBounds = [&](D2D1_RECT_F const &b) {
                if (b.right <= b.left || b.bottom <= b.top) return;
                dLeft = std::min(dLeft, b.left);
                dTop = std::min(dTop, b.top);
                dRight = std::max(dRight, b.right);
                dBottom = std::max(dBottom, b.bottom);
            };
            for (size_t k = prefix; k < prevEnd; ++k) includeBounds(lastPaintedIndexed[k].bounds);
            for (size_t k = prefix; k < curEnd; ++k) includeBounds(curIndexed[k].bounds);
            if (nextW > paintedW) {
                includeBounds(D2D1::RectF(static_cast<float>(paintedW) / nextScale, 0.0f,
                                          static_cast<float>(nextW) / nextScale, static_cast<float>(nextH) / nextScale));
            }
            if (nextH > paintedH) {
                includeBounds(D2D1::RectF(0.0f, static_cast<float>(paintedH) / nextScale,
                                          static_cast<float>(nextW) / nextScale, static_cast<float>(nextH) / nextScale));
            }
            if (dRight <= dLeft || dBottom <= dTop) {
                singleBrush.Scale({invScale, invScale});
                singleVisual.Size({paintW, paintH});
                singleVisual.IsVisible(true);
                paintedW = nextW;
                paintedH = nextH;
                lastPaintedIndexed = std::move(curIndexed);
                dirty = false;
                return;
            }
            int32_t x0 = std::clamp(static_cast<int32_t>(std::floor(dLeft * nextScale)) - 1, 0, nextW);
            int32_t y0 = std::clamp(static_cast<int32_t>(std::floor(dTop * nextScale)) - 1, 0, nextH);
            int32_t x1 = std::clamp(static_cast<int32_t>(std::ceil(dRight * nextScale)) + 1, 0, nextW);
            int32_t y1 = std::clamp(static_cast<int32_t>(std::ceil(dBottom * nextScale)) + 1, 0, nextH);
            int64_t dirtyArea = static_cast<int64_t>(std::max(0, x1 - x0)) * static_cast<int64_t>(std::max(0, y1 - y0));
            int64_t fullArea = static_cast<int64_t>(nextW) * static_cast<int64_t>(nextH);
            if (dirtyArea > 0 && dirtyArea * 4 < fullArea * 3) {
                usePartialDirty = true;
                partialRect = RECT{x0, y0, x1, y1};
                float clipL = static_cast<float>(x0) / nextScale;
                float clipT = static_cast<float>(y0) / nextScale;
                float clipR = static_cast<float>(x1) / nextScale;
                float clipB = static_cast<float>(y1) / nextScale;
                partialCmdIndices.reserve(curN);
                for (uint32_t ci = 0; ci < static_cast<uint32_t>(curN); ++ci) {
                    auto const &b = curIndexed[ci].bounds;
                    if (b.right > clipL && b.left < clipR && b.bottom > clipT && b.top < clipB) {
                        partialCmdIndices.push_back(ci);
                    }
                }
            }
        }

        // Parallel CPU DirectWrite pre-shaping before entering single-surface D2D BeginDraw.
        {
            if (usePartialDirty) {
                preShapeUncachedTextCommands(dev, commands, curIndexed, partialCmdIndices);
            } else if (curIndexed.size() >= 2) {
                std::vector<uint32_t> allIdx(curIndexed.size());
                for (uint32_t ci = 0; ci < static_cast<uint32_t>(curIndexed.size()); ++ci) allIdx[ci] = ci;
                preShapeUncachedTextCommands(dev, commands, curIndexed, allIdx);
            }
        }

        for (int attempt = 0; attempt < 2; ++attempt) {
            compGraphics = dev.ensureCompGraphics(compositor);
            if (!compGraphics) return;
            bool fullRedraw = false;
            if (!singleSurface || deviceGen != dev.generation) {
                singleSurface = compGraphics.CreateDrawingSurface2(
                    winrt::Windows::Graphics::SizeInt32{allocW, allocH},
                    directx::DirectXPixelFormat::B8G8R8A8UIntNormalized,
                    directx::DirectXAlphaMode::Premultiplied);
                singleDrawnOnce = false;
                fullRedraw = true;
                usePartialDirty = false;
                if (!singleVisual) {
                    singleVisual = compositor.CreateSpriteVisual();
                }
                if (!singleVisualAttached) {
                    rootVisual.Children().InsertAtBottom(singleVisual);
                    singleVisualAttached = true;
                }
                if (!singleBrush) {
                    singleBrush = compositor.CreateSurfaceBrush(singleSurface);
                    singleBrush.Stretch(composition::CompositionStretch::None);
                    singleBrush.HorizontalAlignmentRatio(0.0f);
                    singleBrush.VerticalAlignmentRatio(0.0f);
                    singleVisual.Brush(singleBrush);
                } else {
                    singleBrush.Surface(singleSurface);
                }
            } else if (pixelW != allocW || pixelH != allocH) {
                auto interop = singleSurface.as<ICompDrawingSurfaceInterop>();
                HRESULT hr = interop->Resize(SIZE{allocW, allocH});
                if (isDeviceLost(hr)) { dev.d2dDevice = nullptr; singleSurface = nullptr; hasPaintedSnapshot = false; continue; }
                if (FAILED(hr)) { singleSurface = nullptr; hasPaintedSnapshot = false; continue; }
                singleDrawnOnce = false;
                fullRedraw = true;
                usePartialDirty = false;
            }

            auto interop = singleSurface.as<ICompDrawingSurfaceInterop>();
            RECT update = usePartialDirty ? partialRect : RECT{0, 0, nextW, nextH};
            RECT const *updatePtr = (fullRedraw || !singleDrawnOnce) ? nullptr : &update;
            winrt::com_ptr<ID2D1DeviceContext> dc;
            POINT offset{0, 0};
            double bd0 = perfCounters.enabled ? perfNowMs() : 0.0;
            HRESULT hr = interop->BeginDraw(updatePtr, __uuidof(ID2D1DeviceContext), dc.put_void(), &offset);
            if (isDeviceLost(hr)) { dev.d2dDevice = nullptr; singleSurface = nullptr; hasPaintedSnapshot = false; continue; }
            if (FAILED(hr)) return;

            dc->SetDpi(96.0f * nextScale, 96.0f * nextScale);
            dc->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
            if (dev.renderingParams) dc->SetTextRenderingParams(dev.renderingParams.get());
            if (usePartialDirty && updatePtr != nullptr) {
                dc->SetTransform(D2D1::Matrix3x2F::Translation(
                    static_cast<float>(offset.x - update.left) / nextScale,
                    static_cast<float>(offset.y - update.top) / nextScale));
                dc->Clear(D2D1::ColorF(0, 0, 0, 0));
                replayTileCommands(dc.get(), commands, curIndexed, curClips, partialCmdIndices, isDark);
            } else {
                dc->SetTransform(D2D1::Matrix3x2F::Translation(offset.x / nextScale,
                                                               offset.y / nextScale));
                dc->Clear(D2D1::ColorF(0, 0, 0, 0));
                std::vector<uint32_t> allIndices(curIndexed.size());
                for (uint32_t ci = 0; ci < static_cast<uint32_t>(curIndexed.size()); ++ci) allIndices[ci] = ci;
                replayTileCommands(dc.get(), commands, curIndexed, curClips, allIndices, isDark);
            }
            dc = nullptr;
            hr = interop->EndDraw();
            if (perfCounters.enabled) {
                perfCounters.displayBeginEndMs += perfNowMs() - bd0;
                perfCounters.tilePaintCount += 1.0;
            }
            if (isDeviceLost(hr)) { dev.d2dDevice = nullptr; singleSurface = nullptr; hasPaintedSnapshot = false; continue; }
            if (FAILED(hr)) return;

            pixelW = allocW;
            pixelH = allocH;
            deviceGen = dev.generation;
            singleDrawnOnce = true;
            singleBrush.Scale({invScale, invScale});
            singleVisual.Offset({0.0f, 0.0f, 0.0f});
            singleVisual.Size({paintW, paintH});
            singleVisual.IsVisible(true);
            paintedW = nextW;
            paintedH = nextH;
            scale = nextScale;
            lastIsDark = isDark;
            dirty = false;
            if (nextW > 64 && nextH > 64) {
                lastPaintedIndexed = std::move(curIndexed);
                hasPaintedSnapshot = true;
            } else {
                hasPaintedSnapshot = false;
                lastPaintedIndexed.clear();
            }
            return;
        }
    }

    // Test-only CPU readback of the GPU DirectComposition DisplayLayer for `swiftomniui_winui_pixels`,
    // since WinUI `RenderTargetBitmap` omits `ElementCompositionPreview::SetElementChildVisual`.
    bool samplePixels(controls::Panel const &owner, double const *points, int32_t count, uint32_t *argb) {
        if (count <= 0 || !points || !argb) return true;
        if (commands.ints.empty()) {
            for (int32_t i = 0; i < count; ++i) argb[i] = 0;
            return true;
        }
        auto &dev = gpu();
        dev.ensure();
        bool isDark = owner.ActualTheme() == xaml::ElementTheme::Dark;
        float sampleScale = 1.0f;
        if (auto root = owner.XamlRoot()) {
            sampleScale = static_cast<float>(std::max(1.0, root.RasterizationScale()));
        }
        double minX = 1e9, minY = 1e9, maxX = -1e9, maxY = -1e9;
        for (int32_t i = 0; i < count; ++i) {
            double px = points[2 * i] - visualOffsetX;
            double py = points[2 * i + 1] - visualOffsetY;
            minX = std::min(minX, px);
            minY = std::min(minY, py);
            maxX = std::max(maxX, px);
            maxY = std::max(maxY, py);
        }
        if ((maxX - minX) * sampleScale > 3800.0 || (maxY - minY) * sampleScale > 3800.0) {
            for (int32_t i = 0; i < count; ++i) {
                if (!samplePixels(owner, points + 2 * i, 1, argb + i)) return false;
            }
            return true;
        }
        int32_t px0 = static_cast<int32_t>(std::floor(minX * sampleScale)) - 2;
        int32_t py0 = static_cast<int32_t>(std::floor(minY * sampleScale)) - 2;
        int32_t px1 = static_cast<int32_t>(std::ceil(maxX * sampleScale)) + 3;
        int32_t py1 = static_cast<int32_t>(std::ceil(maxY * sampleScale)) + 3;
        int32_t bmpW = std::clamp(px1 - px0, 1, 4096);
        int32_t bmpH = std::clamp(py1 - py0, 1, 4096);

        winrt::com_ptr<ID2D1DeviceContext> dc;
        if (FAILED(dev.d2dDevice->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, dc.put()))) return false;
        D2D1_BITMAP_PROPERTIES1 targetProps = D2D1::BitmapProperties1(
            D2D1_BITMAP_OPTIONS_TARGET,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
            96.0f * sampleScale, 96.0f * sampleScale);
        winrt::com_ptr<ID2D1Bitmap1> targetBmp;
        if (FAILED(dc->CreateBitmap(D2D1::SizeU(static_cast<UINT32>(bmpW), static_cast<UINT32>(bmpH)),
                                    nullptr, 0, targetProps, targetBmp.put()))) return false;

        std::vector<IndexedClipNode> localClips;
        std::vector<IndexedDrawCmd> localIndexed = buildIndexedCommands(commands, localClips);
        float clipL = static_cast<float>(px0) / sampleScale;
        float clipT = static_cast<float>(py0) / sampleScale;
        float clipR = static_cast<float>(px0 + bmpW) / sampleScale;
        float clipB = static_cast<float>(py0 + bmpH) / sampleScale;
        std::vector<uint32_t> hitIndices;
        hitIndices.reserve(localIndexed.size());
        for (uint32_t ci = 0; ci < static_cast<uint32_t>(localIndexed.size()); ++ci) {
            auto const &b = localIndexed[ci].bounds;
            if (b.right > clipL && b.left < clipR && b.bottom > clipT && b.top < clipB) {
                hitIndices.push_back(ci);
            }
        }

        dc->SetTarget(targetBmp.get());
        dc->SetDpi(96.0f * sampleScale, 96.0f * sampleScale);
        dc->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
        if (dev.renderingParams) dc->SetTextRenderingParams(dev.renderingParams.get());
        dc->BeginDraw();
        dc->SetTransform(D2D1::Matrix3x2F::Translation(-clipL, -clipT));
        dc->Clear(D2D1::ColorF(0, 0, 0, 0));
        replayTileCommands(dc.get(), commands, localIndexed, localClips, hitIndices, isDark);
        if (FAILED(dc->EndDraw())) return false;

        D2D1_BITMAP_PROPERTIES1 cpuProps = D2D1::BitmapProperties1(
            D2D1_BITMAP_OPTIONS_CPU_READ | D2D1_BITMAP_OPTIONS_CANNOT_DRAW,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
            96.0f * sampleScale, 96.0f * sampleScale);
        winrt::com_ptr<ID2D1Bitmap1> cpuBmp;
        if (FAILED(dc->CreateBitmap(D2D1::SizeU(static_cast<UINT32>(bmpW), static_cast<UINT32>(bmpH)),
                                    nullptr, 0, cpuProps, cpuBmp.put()))) return false;
        D2D1_POINT_2U dstPt{0, 0};
        D2D1_RECT_U srcRect{0, 0, static_cast<UINT32>(bmpW), static_cast<UINT32>(bmpH)};
        if (FAILED(cpuBmp->CopyFromBitmap(&dstPt, targetBmp.get(), &srcRect))) return false;

        D2D1_MAPPED_RECT mapped{};
        if (FAILED(cpuBmp->Map(D2D1_MAP_OPTIONS_READ, &mapped))) return false;
        for (int32_t i = 0; i < count; ++i) {
            double ox = points[2 * i];
            double oy = points[2 * i + 1];
            if (visualClipEnabled) {
                double clipW = lastWidth > 0 ? lastWidth : owner.ActualWidth();
                double clipH = lastHeight > 0 ? lastHeight : owner.ActualHeight();
                if (ox < visualClipL || oy < visualClipT || ox >= clipW - visualClipR || oy >= clipH - visualClipB) {
                    argb[i] = 0;
                    continue;
                }
            }
            double px = ox - visualOffsetX;
            double py = oy - visualOffsetY;
            int32_t sx = static_cast<int32_t>(std::floor(px * sampleScale)) - px0;
            int32_t sy = static_cast<int32_t>(std::floor(py * sampleScale)) - py0;
            if (sx < 0 || sy < 0 || sx >= bmpW || sy >= bmpH) {
                argb[i] = 0;
                continue;
            }
            uint8_t const *p = mapped.bits + static_cast<size_t>(sy) * mapped.pitch + static_cast<size_t>(sx) * 4;
            uint32_t a = p[3], r = p[2], g = p[1], b = p[0];
            if (visualOpacity < 0.999f) {
                float op = std::clamp(visualOpacity, 0.0f, 1.0f);
                a = static_cast<uint32_t>(std::lround(a * op));
                r = static_cast<uint32_t>(std::lround(r * op));
                g = static_cast<uint32_t>(std::lround(g * op));
                b = static_cast<uint32_t>(std::lround(b * op));
            }
            argb[i] = (a << 24) | (r << 16) | (g << 8) | b;
        }
        cpuBmp->Unmap();
        return true;
    }
};

DisplayLayer::DisplayLayer() : impl(std::make_shared<Impl>()) {}
DisplayLayer::~DisplayLayer() {
    if (impl) impl->revokeAll();
}

void DisplayLayer::enableViewportTiling(controls::Panel const &owner) {
    impl->viewportTiled = true;
    impl->persistentTileContainer = true;
    impl->ensureVisualHostAttached(owner);
}

bool DisplayLayer::hasPersistentTileContainer() const {
    return impl->persistentTileContainer;
}

void DisplayLayer::setCommands(EncodedDisplayCommands commands, controls::Panel const &owner, bool insideArrange) {
    if (impl->viewportTiled) {
        if (impl->persistentTileContainer && commands.ints.empty()) {
            impl->commands = {};
            impl->indexedCommands.clear();
            impl->collapseAllTiles();
            impl->dirty = false;
            return;
        }
        impl->releaseAllTiles();
        impl->viewportTiled = false;
        impl->persistentTileContainer = false;
    }
    impl->commands = std::move(commands);
    impl->indexedCommands.clear();
    impl->dirty = true;
    if (insideArrange) return;
    if (impl->commands.ints.empty() || (impl->lastWidth > 0 && impl->lastHeight > 0)) {
        impl->paint(owner, impl->lastWidth, impl->lastHeight, false);
    }
}

void DisplayLayer::setViewportCommands(EncodedDisplayCommands commands,
                                       float originX, float originY, float tileW, float tileH,
                                       controls::Panel const &owner, bool insideArrange) {
    impl->viewportTiled = true;
    impl->tileOriginX = originX;
    impl->tileOriginY = originY;
    impl->tileWidth = tileW;
    impl->tileHeight = tileH;
    impl->commands = std::move(commands);
    impl->indexedCommands = buildIndexedCommands(impl->commands, impl->indexedClips);
    impl->dirty = true;
    if (insideArrange) return;
    impl->paintTiled(owner, false);
}

void DisplayLayer::updateViewportWindow(float originX, float originY, float tileW, float tileH,
                                        controls::Panel const &owner, bool insideArrange) {
    if (!impl->viewportTiled) return;
    if (impl->tileOriginX == originX && impl->tileOriginY == originY
        && impl->tileWidth == tileW && impl->tileHeight == tileH && !impl->dirty) {
        return;
    }
    // Zero-work fast path: when scrolling smoothly within the already-painted 512px tile grid
    // (no new tile indices entering or leaving), skip paintTiled, binning, and hashing completely!
    if (!impl->dirty && impl->hasPaintedTileGrid && impl->scale > 0.0f && tileW > 0.0f && tileH > 0.0f) {
        const float nextScale = impl->scale;
        const int32_t stepPxY = std::clamp(static_cast<int32_t>(std::lround(512.0f * nextScale)), 512, 1024);
        const float rightDip = std::max(0.0f, originX + tileW);
        const int32_t rightPx = static_cast<int32_t>(std::ceil(rightDip * nextScale));
        const bool singleColX = (originX >= 0.0f && rightPx > 0 && rightPx <= 4096);
        const int32_t stepPxX = singleColX
            ? rightPx
            : std::clamp(static_cast<int32_t>(std::lround(512.0f * nextScale)), 256, 2048);
        int32_t tx0 = singleColX ? 0 : static_cast<int32_t>(std::floor((originX * nextScale) / static_cast<float>(stepPxX)));
        int32_t tx1 = singleColX ? 0 : static_cast<int32_t>(std::floor(std::max(originX * nextScale, (originX + tileW) * nextScale - 0.5f) / static_cast<float>(stepPxX)));
        int32_t ty0 = static_cast<int32_t>(std::floor((originY * nextScale) / static_cast<float>(stepPxY)));
        int32_t ty1 = static_cast<int32_t>(std::floor(std::max(originY * nextScale, (originY + tileH) * nextScale - 0.5f) / static_cast<float>(stepPxY)));
        if (tx1 - tx0 >= 32) tx1 = tx0 + 31;
        if (ty1 - ty0 >= 32) ty1 = ty0 + 31;
        if (tx0 == impl->paintedTileTx0 && tx1 == impl->paintedTileTx1
            && ty0 == impl->paintedTileTy0 && ty1 == impl->paintedTileTy1
            && singleColX == impl->paintedTileSingleColX && stepPxX == impl->paintedTileStepPxX) {
            impl->tileOriginX = originX;
            impl->tileOriginY = originY;
            impl->tileWidth = tileW;
            impl->tileHeight = tileH;
            return;
        }
    }
    impl->tileOriginX = originX;
    impl->tileOriginY = originY;
    impl->tileWidth = tileW;
    impl->tileHeight = tileH;
    impl->dirty = true;
    if (insideArrange) return;
    if (!impl->paintTiled(owner, false)) {
        impl->schedulePaint(owner);
    }
}

xaml::UIElement DisplayLayer::tileElement() const {
    return impl->visualHost;
}

void DisplayLayer::setVisualOffset(float x, float y) {
    if (impl->visualOffsetX == x && impl->visualOffsetY == y) return;
    impl->visualOffsetX = x;
    impl->visualOffsetY = y;
    if (impl->rootVisual) {
        impl->rootVisual.Offset({x, y, 0.0f});
    }
}

void DisplayLayer::setVisualClip(bool enabled, float left, float top, float right, float bottom) {
    impl->visualClipEnabled = enabled;
    impl->visualClipL = left;
    impl->visualClipT = top;
    impl->visualClipR = right;
    impl->visualClipB = bottom;
    impl->applyRootVisualProps();
}

void DisplayLayer::setVisualOpacity(float opacity) {
    if (impl->visualOpacity == opacity) return;
    impl->visualOpacity = opacity;
    if (impl->rootVisual) {
        impl->rootVisual.Opacity(opacity);
    }
}

void DisplayLayer::setVisualTransform2D(float centerX, float centerY, float scaleX, float scaleY, float rotationDeg) {
    impl->visualCenterX = centerX;
    impl->visualCenterY = centerY;
    impl->visualScaleX = scaleX;
    impl->visualScaleY = scaleY;
    impl->visualRotationDeg = rotationDeg;
    impl->applyRootVisualProps();
}

bool DisplayLayer::samplePixels(controls::Panel const &owner, double const *points, int32_t count, uint32_t *argb) {
    try {
        return impl->samplePixels(owner, points, count, argb);
    } catch (...) {
        return false;
    }
}

void DisplayLayer::arrange(controls::Panel const &owner, float width, float height) {
    try {
        impl->lastWidth = width;
        impl->lastHeight = height;
        if (impl->visualHost) {
            float w = std::max(0.0f, width);
            float h = std::max(0.0f, height);
            impl->visualHost.Measure({w, h});
            impl->visualHost.Arrange(winrt::Windows::Foundation::Rect{0, 0, w, h});
        }
        if (impl->rootVisual) {
            impl->rootVisual.Size({std::max(0.0f, width), std::max(0.0f, height)});
        }
        if (impl->viewportTiled) {
            if (impl->dirty && impl->rootVisual) {
                impl->paintTiled(owner, true);
            }
            if (impl->dirty) {
                impl->schedulePaint(owner);
            }
            return;
        }
        // When the DirectComposition visual host is already attached and bounded,
        // repaint synchronously into the CompositionDrawingSurface right inside Arrange
        // so GPU visuals stay 100% frame-locked with sidebar/window resizes (zero lag/gaps!).
        if (impl->rootVisual && !impl->commands.ints.empty()
            && std::isfinite(width) && std::isfinite(height) && width > 0 && height > 0
            && width * height <= 2560.0f * 1600.0f) {
            impl->paint(owner, width, height, true);
            return;
        }
        if (impl->singleVisual && impl->singleDrawnOnce && width > 0 && height > 0) {
            impl->singleVisual.Size({width, height});
        }
        impl->schedulePaint(owner);
    } catch (...) {
        report("arranging a panel's GPU display layer");
    }
}

void DisplayLayer::flushPendingPaint(controls::Panel const &owner) {
    try {
        if (impl->viewportTiled) {
            if (impl->dirty) {
                impl->paintTiled(owner, false);
            }
        } else if (impl->dirty && (impl->commands.ints.empty() || (impl->lastWidth > 0 && impl->lastHeight > 0))) {
            impl->paint(owner, impl->lastWidth, impl->lastHeight, false);
        }
    } catch (...) {
        report("flushing a panel's pending GPU display layer paint");
    }
}

xaml::FrameworkElement DisplayLayer::tileElementAt(float, float, float &, float &) const {
    return nullptr;
}

void DisplayLayer::clear(controls::Panel const &owner, bool insideArrange) {
    impl->renderRevoker.revoke();
    impl->commands = {};
    impl->indexedCommands.clear();
    if (impl->viewportTiled) {
        if (impl->persistentTileContainer || insideArrange) {
            impl->collapseAllTiles();
            impl->dirty = false;
            return;
        }
        impl->detachVisualHost(owner);
        impl->viewportTiled = false;
        return;
    }
    if (insideArrange) {
        impl->hideSingleVisual();
    } else {
        impl->detachVisualHost(owner);
    }
    impl->dirty = false;
}

bool DisplayLayer::isEmpty() const {
    return impl->commands.ints.empty();
}

static std::wstring utf8ToWstringFast(char const *utf8) {
    if (!utf8 || !*utf8) return {};
    int len = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
    if (len <= 1) return {};
    std::wstring out(static_cast<size_t>(len - 1), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, utf8, -1, out.data(), len - 1);
    return out;
}

extern "C" void swiftomniui_winui_dwrite_measure(
    char const *utf8, char const *family, double fontSize, int32_t weight, bool italic,
    int32_t lineLimit, double lineSpacing, double lineHeight,
    double maxWidth, double maxHeight, double *sizeOut, bool *unwrappedOut
) {
    try {
        if (!sizeOut) return;
        sizeOut[0] = 0;
        sizeOut[1] = 0;
        if (unwrappedOut) *unwrappedOut = false;
        auto &dev = gpu();
        dev.ensure();
        auto wide = utf8ToWstringFast(utf8);
        if (wide.empty()) {
            if (unwrappedOut) *unwrappedOut = true;
            return;
        }

        TextLayoutKey key;
        key.defaultFamily = (family && *family) ? utf8ToWstringFast(family) : dev.defaultFamily;
        key.defaultFontSizeBits = floatBitsNormalized(static_cast<float>(fontSize));
        key.defaultWeight = weight;
        key.defaultItalic = italic;
        key.alignment = 0;
        key.vAlign = 0;
        key.lineLimit = lineLimit;
        key.lineSpacingBits = floatBitsNormalized(static_cast<float>(lineSpacing));
        key.lineHeightBits = floatBitsNormalized(static_cast<float>(lineHeight));
        key.charSpacingBits = floatBitsNormalized(0.0f);
        float w = (std::isfinite(maxWidth) && maxWidth > 0) ? static_cast<float>(maxWidth) : 1000000.0f;
        float h = (std::isfinite(maxHeight) && maxHeight > 0) ? static_cast<float>(maxHeight) : 1000000.0f;
        key.maxWBits = floatBitsNormalized(w);
        key.maxHBits = floatBitsNormalized(h);
        CachedRunSpec run;
        run.text = std::move(wide);
        key.runs.push_back(std::move(run));

        auto entry = getOrCreateTextLayout(dev, key);
        if (!entry) return;
        bool unwrapped = !entry->isTrimmed
            && entry->lineCount <= 1 + entry->explicitBreaks
            && (lineLimit <= 0 || static_cast<int32_t>(entry->lineCount) <= lineLimit)
            && (!std::isfinite(maxWidth) || maxWidth <= 0 || entry->measuredW <= maxWidth);
        if (unwrappedOut) *unwrappedOut = unwrapped;
        double measuredW = entry->measuredW;
        if (std::isfinite(maxWidth) && maxWidth > 0 && measuredW > maxWidth) {
            measuredW = maxWidth;
        }
        sizeOut[0] = measuredW;
        sizeOut[1] = entry->measuredH;
    } catch (...) {
        report("measuring text with DirectWrite");
    }
}

extern "C" void swiftomniui_winui_dwrite_measure_encoded(
    int32_t const *ints, int32_t intCount,
    double const *doubles, int32_t doubleCount,
    char const *const *strings, int32_t stringCount,
    double maxWidth, double maxHeight, double *sizeOut, bool *unwrappedOut
) {
    try {
        if (!sizeOut) return;
        sizeOut[0] = 0;
        sizeOut[1] = 0;
        if (unwrappedOut) *unwrappedOut = false;
        if (intCount <= 0 || !ints) return;
        auto &dev = gpu();
        dev.ensure();

        EncodedDisplayCommands cmds;
        cmds.ints.assign(ints, ints + intCount);
        if (doubleCount > 0 && doubles) cmds.doubles.assign(doubles, doubles + doubleCount);
        if (stringCount > 0 && strings) {
            cmds.strings.reserve(static_cast<size_t>(stringCount));
            for (int32_t i = 0; i < stringCount; ++i) {
                cmds.strings.push_back(utf8ToWstringFast(strings[i]));
            }
        }
        CmdReader r{cmds, nullptr};
        if (static_cast<Op>(r.nextInt()) != Op::Text) return;
        D2D1_RECT_F rect{};
        uint32_t defaultColor = 0;
        float opacity = 1.0f;
        TextLayoutKey key;
        if (!parseOpTextPayload(r, dev, rect, defaultColor, opacity, key)) return;
        float w = (std::isfinite(maxWidth) && maxWidth > 0) ? static_cast<float>(maxWidth) : 1000000.0f;
        float h = (std::isfinite(maxHeight) && maxHeight > 0) ? static_cast<float>(maxHeight) : 1000000.0f;
        key.maxWBits = floatBitsNormalized(w);
        key.maxHBits = floatBitsNormalized(h);
        key.vAlign = 0;

        auto entry = getOrCreateTextLayout(dev, key);
        if (!entry) return;
        bool unwrapped = !entry->isTrimmed
            && entry->lineCount <= 1 + entry->explicitBreaks
            && (key.lineLimit <= 0 || static_cast<int32_t>(entry->lineCount) <= key.lineLimit)
            && (!std::isfinite(maxWidth) || maxWidth <= 0 || entry->measuredW <= maxWidth);
        if (unwrappedOut) *unwrappedOut = unwrapped;
        double measuredW = entry->measuredW;
        if (std::isfinite(maxWidth) && maxWidth > 0 && measuredW > maxWidth) {
            measuredW = maxWidth;
        }
        sizeOut[0] = measuredW;
        sizeOut[1] = entry->measuredH;
    } catch (...) {
        report("measuring encoded rich text with DirectWrite");
    }
}

PerfCounters swiftomniui::perfCounters{};

extern "C" void swiftomniui_winui_perf_profile_set(bool enabled) {
    perfCounters = PerfCounters{};
    perfCounters.enabled = enabled;
}

extern "C" void swiftomniui_winui_perf_profile_read(double *out8) {
    if (!out8) return;
    out8[0] = perfCounters.panelMeasureMs;
    out8[1] = perfCounters.panelArrangeMs;
    out8[2] = perfCounters.displayPaintMs;
    out8[3] = perfCounters.displayPaintTiledMs;
    out8[4] = perfCounters.displayBeginEndMs;
    out8[5] = perfCounters.acrylicMs;
    out8[6] = perfCounters.layoutCommittedMs;
    out8[7] = perfCounters.tilePaintCount;
}

extern "C" int32_t swiftomniui_winui_dwrite_selection_geometry(
    char const *utf8, char const *family, double fontSize, int32_t weight, bool italic,
    int32_t alignment, int32_t lineLimit, double lineSpacing, double lineHeight,
    double maxWidth, double maxHeight, double *rectsOut, int32_t utf16Capacity
) {
    try {
        if (!rectsOut || utf16Capacity <= 0) return 0;
        auto &dev = gpu();
        dev.ensure();
        auto wide = text(utf8);
        if (wide.empty()) return 0;

        TextLayoutKey key;
        key.defaultFamily = (family && *family) ? std::wstring(text(family)) : dev.defaultFamily;
        key.defaultFontSizeBits = floatBitsNormalized(static_cast<float>(fontSize));
        key.defaultWeight = weight;
        key.defaultItalic = italic;
        key.alignment = alignment;
        key.vAlign = 0;
        key.lineLimit = lineLimit;
        key.lineSpacingBits = floatBitsNormalized(static_cast<float>(lineSpacing));
        key.lineHeightBits = floatBitsNormalized(static_cast<float>(lineHeight));
        key.charSpacingBits = floatBitsNormalized(0.0f);
        float w = (std::isfinite(maxWidth) && maxWidth > 0) ? static_cast<float>(maxWidth) : 1000000.0f;
        float h = (std::isfinite(maxHeight) && maxHeight > 0) ? static_cast<float>(maxHeight) : 1000000.0f;
        key.maxWBits = floatBitsNormalized(w);
        key.maxHBits = floatBitsNormalized(h);
        CachedRunSpec run;
        run.text = std::move(wide);
        key.runs.push_back(std::move(run));

        auto entry = getOrCreateTextLayout(dev, key);
        if (!entry) return 0;
        return fillSelectionRectsFromEntry(*entry, alignment, rectsOut, utf16Capacity);
    } catch (...) {
        report("reading DirectWrite text selection geometry");
        return 0;
    }
}

extern "C" int32_t swiftomniui_winui_dwrite_selection_geometry_encoded(
    int32_t const *ints, int32_t intCount,
    double const *doubles, int32_t doubleCount,
    char const *const *strings, int32_t stringCount,
    double maxWidth, double maxHeight, double *rectsOut, int32_t utf16Capacity
) {
    try {
        if (!rectsOut || utf16Capacity <= 0 || intCount <= 0 || !ints) return 0;
        auto &dev = gpu();
        dev.ensure();

        EncodedDisplayCommands cmds;
        cmds.ints.assign(ints, ints + intCount);
        if (doubleCount > 0 && doubles) cmds.doubles.assign(doubles, doubles + doubleCount);
        if (stringCount > 0 && strings) {
            cmds.strings.reserve(static_cast<size_t>(stringCount));
            for (int32_t i = 0; i < stringCount; ++i) {
                cmds.strings.push_back(utf8ToWstringFast(strings[i]));
            }
        }
        CmdReader r{cmds, nullptr};
        if (static_cast<Op>(r.nextInt()) != Op::Text) return 0;
        D2D1_RECT_F rect{};
        uint32_t defaultColor = 0;
        float opacity = 1.0f;
        TextLayoutKey key;
        if (!parseOpTextPayload(r, dev, rect, defaultColor, opacity, key)) return 0;
        float w = (std::isfinite(maxWidth) && maxWidth > 0) ? static_cast<float>(maxWidth) : 1000000.0f;
        float h = (std::isfinite(maxHeight) && maxHeight > 0) ? static_cast<float>(maxHeight) : 1000000.0f;
        key.maxWBits = floatBitsNormalized(w);
        key.maxHBits = floatBitsNormalized(h);
        key.vAlign = 0;

        auto entry = getOrCreateTextLayout(dev, key);
        if (!entry) return 0;
        return fillSelectionRectsFromEntry(*entry, key.alignment, rectsOut, utf16Capacity);
    } catch (...) {
        report("reading encoded DirectWrite text selection geometry");
        return 0;
    }
}

extern "C" int64_t swiftomniui_winui_display_register_bitmap(uint8_t const *rgba, int32_t width, int32_t height) {
    if (!rgba || width <= 0 || height <= 0 || width > 32768 || height > 32768) return 0;
    try {
        size_t pixelCount = static_cast<size_t>(width) * static_cast<size_t>(height);
        MemoryBitmapData data;
        data.width = width;
        data.height = height;
        data.pbgra.resize(pixelCount * 4);
        for (size_t i = 0; i < pixelCount; ++i) {
            uint8_t r = rgba[i * 4 + 0];
            uint8_t g = rgba[i * 4 + 1];
            uint8_t b = rgba[i * 4 + 2];
            uint8_t a = rgba[i * 4 + 3];
            data.pbgra[i * 4 + 0] = static_cast<uint8_t>((static_cast<uint32_t>(b) * a + 127) / 255);
            data.pbgra[i * 4 + 1] = static_cast<uint8_t>((static_cast<uint32_t>(g) * a + 127) / 255);
            data.pbgra[i * 4 + 2] = static_cast<uint8_t>((static_cast<uint32_t>(r) * a + 127) / 255);
            data.pbgra[i * 4 + 3] = a;
        }
        int64_t id = nextMemoryBitmapID++;
        memoryBitmapStore().emplace(id, std::move(data));
        return id;
    } catch (...) {
        return 0;
    }
}

extern "C" void swiftomniui_winui_display_unregister_bitmap(int64_t id) {
    if (id <= 0) return;
    memoryBitmapStore().erase(id);
    gpu().memBitmaps.erase(id);
}
