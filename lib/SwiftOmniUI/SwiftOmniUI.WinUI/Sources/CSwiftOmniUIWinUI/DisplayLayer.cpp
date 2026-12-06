// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

#include "DisplayLayer.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <unordered_map>

#include <d2d1_3.h>
#include <d3d11.h>
#include <dwrite_1.h>
#include <shlwapi.h>
#include <wincodec.h>
#include <microsoft.ui.xaml.media.dxinterop.h>
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>

using namespace swiftomniui;
namespace media = winrt::Microsoft::UI::Xaml::Media;
namespace imaging = winrt::Microsoft::UI::Xaml::Media::Imaging;

namespace {

enum class Op : int32_t {
    RoundedRect = 1,
    Ellipse = 2,
    Path = 3,
    Image = 4,
    Symbol = 5,
    Text = 6,
    PushClip = 7,
    PopClip = 8,
};

struct TextFormatKey {
    std::wstring family;
    uint32_t fontSizeBits;
    int32_t weight;
    int32_t alignment;
    bool italic;
    bool noWrap;
    bool centerParagraph;

    bool operator==(TextFormatKey const &o) const {
        return fontSizeBits == o.fontSizeBits && weight == o.weight && alignment == o.alignment
            && italic == o.italic && noWrap == o.noWrap && centerParagraph == o.centerParagraph
            && family == o.family;
    }
};

struct TextFormatKeyHash {
    size_t operator()(TextFormatKey const &k) const {
        size_t h = std::hash<std::wstring>{}(k.family);
        h ^= static_cast<size_t>(k.fontSizeBits) + 0x9e3779b9 + (h << 6) + (h >> 2);
        h ^= static_cast<size_t>(k.weight) + 0x9e3779b9 + (h << 6) + (h >> 2);
        h ^= static_cast<size_t>((k.alignment << 3) | (k.italic ? 4 : 0) | (k.noWrap ? 2 : 0) | (k.centerParagraph ? 1 : 0))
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
    winrt::com_ptr<ID2D1DeviceContext5> svgDc;
    std::wstring defaultFamily;
    wchar_t locale[LOCALE_NAME_MAX_LENGTH] = L"";
    uint32_t generation = 0;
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
        if (FAILED(createD3D(D3D_DRIVER_TYPE_HARDWARE))) {
            winrt::check_hresult(createD3D(D3D_DRIVER_TYPE_WARP));
        }
        if (auto mt = d3d.try_as<ID3D10Multithread>()) {
            mt->SetMultithreadProtected(TRUE);
        }
        winrt::check_hresult(d2dFactory->CreateDevice(d3d.as<IDXGIDevice>().get(), d2dDevice.put()));
        svgDc = nullptr;
        bitmaps.clear();
        svgs.clear();
        svgBitmaps.clear();
        memBitmaps.clear();
        ++generation;
    }

    winrt::com_ptr<IDWriteTextFormat> makeTextFormat(std::wstring const &family, float fontSize, int32_t weight,
                                                     bool italic, int32_t alignment, bool noWrap, bool centerParagraph) {
        float clampedSize = std::max(1.0f, fontSize);
        int32_t clampedWeight = std::clamp(weight, 100, 950);
        uint32_t sizeBits = 0;
        std::memcpy(&sizeBits, &clampedSize, sizeof(sizeBits));
        TextFormatKey key{family.empty() ? defaultFamily : family, sizeBits, clampedWeight, alignment,
                          italic, noWrap, centerParagraph};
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
        if (noWrap && !centerParagraph) {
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

struct SolidBrushPool {
    ID2D1DeviceContext *dc;
    std::unordered_map<uint64_t, winrt::com_ptr<ID2D1SolidColorBrush>> brushes;

    ID2D1SolidColorBrush *get(uint32_t argb, float opacity) {
        uint64_t key = (static_cast<uint64_t>(argb) << 16)
                     | static_cast<uint64_t>(std::clamp(static_cast<int>(opacity * 65535.0f + 0.5f), 0, 65535));
        if (auto it = brushes.find(key); it != brushes.end()) {
            return it->second.get();
        }
        winrt::com_ptr<ID2D1SolidColorBrush> b;
        if (FAILED(dc->CreateSolidColorBrush(argbToColorF(argb, opacity), b.put()))) return nullptr;
        auto *raw = b.get();
        brushes.emplace(key, std::move(b));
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

    winrt::com_ptr<ID2D1Brush> nextBrush(ID2D1DeviceContext *dc, D2D1_RECT_F const &bounds, float opacity) {
        int32_t kind = nextInt();
        if (!ok || kind == 0 || opacity <= 0) return nullptr;
        if (kind == 1) {
            uint32_t argb = static_cast<uint32_t>(nextInt());
            if (((argb >> 24) & 0xFF) == 0) return nullptr;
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
            if (!ok || stops.empty()) return nullptr;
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

D2D1_CAP_STYLE mapCap(int32_t cap) {
    return cap == 1 ? D2D1_CAP_STYLE_ROUND : cap == 2 ? D2D1_CAP_STYLE_SQUARE : D2D1_CAP_STYLE_FLAT;
}

D2D1_LINE_JOIN mapJoin(int32_t join) {
    return join == 1 ? D2D1_LINE_JOIN_ROUND : join == 2 ? D2D1_LINE_JOIN_BEVEL : D2D1_LINE_JOIN_MITER;
}

void replayCommands(ID2D1DeviceContext *dc, EncodedDisplayCommands const &cmd, bool isDark) {
    auto &dev = gpu();
    SolidBrushPool brushPool{dc};
    CmdReader r{cmd, &brushPool};
    std::vector<bool> clipStack;

    while (r.more()) {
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
            auto fill = r.nextBrush(dc, rect, opacity);
            auto stroke = r.nextBrush(dc, rect, opacity);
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
            auto fill = r.nextBrush(dc, rect, opacity);
            auto stroke = r.nextBrush(dc, rect, opacity);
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
            auto fill = r.nextBrush(dc, rect, opacity);
            auto stroke = r.nextBrush(dc, rect, opacity);
            if (!r.ok || pathData.empty() || (!fill && (!stroke || strokeW <= 0))) break;

            winrt::com_ptr<ID2D1PathGeometry> geo;
            if (FAILED(dev.d2dFactory->CreatePathGeometry(geo.put()))) break;
            winrt::com_ptr<ID2D1GeometrySink> sink;
            if (FAILED(geo->Open(sink.put()))) break;
            sink->SetFillMode(evenOdd ? D2D1_FILL_MODE_ALTERNATE : D2D1_FILL_MODE_WINDING);
            bool open = false;
            size_t p = 0;
            while (p < pathData.size()) {
                int32_t kind = static_cast<int32_t>(pathData[p++]);
                if (kind == 0 && p + 2 <= pathData.size()) {
                    if (open) sink->EndFigure(D2D1_FIGURE_END_OPEN);
                    float x = rect.left + static_cast<float>(pathData[p++]);
                    float y = rect.top + static_cast<float>(pathData[p++]);
                    sink->BeginFigure(D2D1::Point2F(x, y), D2D1_FIGURE_BEGIN_FILLED);
                    open = true;
                } else if (kind == 1 && p + 2 <= pathData.size()) {
                    float x = rect.left + static_cast<float>(pathData[p++]);
                    float y = rect.top + static_cast<float>(pathData[p++]);
                    if (open) sink->AddLine(D2D1::Point2F(x, y));
                } else if (kind == 2 && p + 6 <= pathData.size()) {
                    float c1x = rect.left + static_cast<float>(pathData[p++]);
                    float c1y = rect.top + static_cast<float>(pathData[p++]);
                    float c2x = rect.left + static_cast<float>(pathData[p++]);
                    float c2y = rect.top + static_cast<float>(pathData[p++]);
                    float x = rect.left + static_cast<float>(pathData[p++]);
                    float y = rect.top + static_cast<float>(pathData[p++]);
                    if (open) sink->AddBezier(D2D1::BezierSegment(D2D1::Point2F(c1x, c1y), D2D1::Point2F(c2x, c2y), D2D1::Point2F(x, y)));
                } else if (kind == 3 && p + 4 <= pathData.size()) {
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
            if (auto fmt = dev.makeTextFormat(fluentFamily, fontSize, weight, false, 1, true, true)) {
                if (auto *brush = brushPool.get(tint, opacity)) {
                    dc->DrawText(glyph.c_str(), static_cast<UINT32>(glyph.size()), fmt.get(), rect, brush);
                }
            }
            break;
        }
        case Op::Text: {
            int32_t runCount = r.nextInt();
            int32_t rawAlign = r.nextInt();
            int32_t alignment = rawAlign & 0xF;
            int32_t vAlign = (rawAlign >> 4) & 0xF;
            int32_t lineLimit = r.nextInt();
            uint32_t defaultColor = static_cast<uint32_t>(r.nextInt());
            if (defaultColor == 0) defaultColor = isDark ? 0xFFFFFFFFu : 0xE4000000u;
            int32_t defaultWeight = r.nextInt();
            bool defaultItalic = r.nextInt() != 0;
            int32_t familyIdx = r.nextInt();
            auto rect = r.nextRect();
            float lineSpacing = static_cast<float>(r.nextDouble());
            float lineHeight = static_cast<float>(r.nextDouble());
            float characterSpacing = static_cast<float>(r.nextDouble());
            float defaultFontSize = static_cast<float>(r.nextDouble());
            float opacity = static_cast<float>(r.nextDouble());

            struct RunSpec {
                uint32_t start, length;
                bool hasColor, hasBg, hasSize, hasWeight, hasItalic, hasFamily, underline, strike;
                uint32_t color, bg;
                float size;
                int32_t weight;
                bool italic;
                int32_t familyIdx;
            };
            std::wstring fullText;
            std::vector<RunSpec> runs;
            runs.reserve(std::max<int32_t>(0, runCount));
            for (int32_t k = 0; k < runCount; ++k) {
                int32_t txtIdx = r.nextInt();
                int32_t flags = r.nextInt();
                RunSpec spec{};
                spec.start = static_cast<uint32_t>(fullText.size());
                auto const &piece = r.stringAt(txtIdx);
                fullText += piece;
                spec.length = static_cast<uint32_t>(piece.size());
                spec.hasColor = (flags & 1) != 0;
                spec.hasBg = (flags & 2) != 0;
                spec.hasSize = (flags & 4) != 0;
                spec.hasWeight = (flags & 8) != 0;
                spec.hasItalic = (flags & 16) != 0;
                spec.hasFamily = (flags & 32) != 0;
                spec.underline = (flags & 64) != 0;
                spec.strike = (flags & 128) != 0;
                if (spec.hasColor) spec.color = static_cast<uint32_t>(r.nextInt());
                if (spec.hasBg) spec.bg = static_cast<uint32_t>(r.nextInt());
                if (spec.hasSize) spec.size = static_cast<float>(r.nextDouble());
                if (spec.hasWeight) spec.weight = r.nextInt();
                if (spec.hasItalic) spec.italic = r.nextInt() != 0;
                if (spec.hasFamily) spec.familyIdx = r.nextInt();
                runs.push_back(spec);
            }
            if (!r.ok || fullText.empty() || opacity <= 0) break;

            auto fmt = dev.makeTextFormat(r.stringAt(familyIdx), defaultFontSize, defaultWeight,
                                          defaultItalic, alignment, lineLimit == 1, false);
            if (!fmt) break;

            float maxW = std::max(1.0f, rect.right - rect.left);
            float maxH = std::max(1.0f, rect.bottom - rect.top);
            winrt::com_ptr<IDWriteTextLayout> layout;
            if (FAILED(dev.dwrite->CreateTextLayout(
                    fullText.c_str(), static_cast<UINT32>(fullText.size()), fmt.get(), maxW, maxH, layout.put()))) {
                break;
            }
            if (vAlign == 1) layout->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
            else if (vAlign == 2) layout->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_FAR);
            if (characterSpacing != 0.0f) {
                if (auto layout1 = layout.try_as<IDWriteTextLayout1>()) {
                    layout1->SetCharacterSpacing(0.0f, characterSpacing, 0.0f,
                                                 DWRITE_TEXT_RANGE{0, static_cast<UINT32>(fullText.size())});
                }
            }
            if (lineHeight > 0) {
                layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, lineHeight, lineHeight * 0.8f);
            } else if (lineSpacing > 0) {
                DWRITE_TEXT_METRICS m{};
                if (SUCCEEDED(layout->GetMetrics(&m)) && m.lineCount > 1) {
                    float single = m.height / static_cast<float>(m.lineCount);
                    float advance = single + lineSpacing;
                    layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, advance, advance * 0.8f);
                }
            }
            for (auto const &spec : runs) {
                if (spec.length == 0) continue;
                DWRITE_TEXT_RANGE range{spec.start, spec.length};
                if (spec.hasSize) layout->SetFontSize(std::max(1.0f, spec.size), range);
                if (spec.hasWeight) layout->SetFontWeight(static_cast<DWRITE_FONT_WEIGHT>(std::clamp(spec.weight, 100, 950)), range);
                if (spec.hasItalic) layout->SetFontStyle(spec.italic ? DWRITE_FONT_STYLE_ITALIC : DWRITE_FONT_STYLE_NORMAL, range);
                if (spec.hasFamily) {
                    auto const &rf = r.stringAt(spec.familyIdx);
                    if (!rf.empty()) layout->SetFontFamilyName(rf.c_str(), range);
                }
                if (spec.underline) layout->SetUnderline(TRUE, range);
                if (spec.strike) layout->SetStrikethrough(TRUE, range);
                if (spec.hasColor) {
                    if (auto *b = brushPool.get(spec.color, opacity)) {
                        layout->SetDrawingEffect(b, range);
                    }
                }
                if (spec.hasBg) {
                    if (auto *bgBrush = brushPool.get(spec.bg, opacity)) {
                        UINT32 hitCount = 0;
                        layout->HitTestTextRange(spec.start, spec.length, rect.left, rect.top, nullptr, 0, &hitCount);
                        if (hitCount > 0) {
                            std::vector<DWRITE_HIT_TEST_METRICS> hits(hitCount);
                            if (SUCCEEDED(layout->HitTestTextRange(spec.start, spec.length, rect.left, rect.top, hits.data(), hitCount, &hitCount))) {
                                for (UINT32 h = 0; h < hitCount; ++h) {
                                    dc->FillRectangle(D2D1::RectF(hits[h].left, hits[h].top,
                                                                  hits[h].left + hits[h].width,
                                                                  hits[h].top + hits[h].height), bgBrush);
                                }
                            }
                        }
                    }
                }
            }
            if (auto *defaultBrush = brushPool.get(defaultColor, opacity)) {
                dc->DrawTextLayout(D2D1::Point2F(rect.left, rect.top), layout.get(), defaultBrush,
                                   D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT | D2D1_DRAW_TEXT_OPTIONS_CLIP);
            }
            break;
        }
        case Op::PushClip: {
            auto rect = r.nextRect();
            (void)r.nextDouble();
            dc->PushAxisAlignedClip(rect, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
            clipStack.push_back(true);
            break;
        }
        case Op::PopClip: {
            if (!clipStack.empty()) {
                dc->PopAxisAlignedClip();
                clipStack.pop_back();
            }
            break;
        }
        }
    }
    while (!clipStack.empty()) {
        dc->PopAxisAlignedClip();
        clipStack.pop_back();
    }
}

bool isDeviceLost(HRESULT hr) {
    return hr == DXGI_ERROR_DEVICE_REMOVED || hr == DXGI_ERROR_DEVICE_RESET || hr == D2DERR_RECREATE_TARGET;
}

} // namespace

struct DisplayLayer::Impl : std::enable_shared_from_this<DisplayLayer::Impl> {
    EncodedDisplayCommands commands;
    imaging::SurfaceImageSource surface{nullptr};
    media::ImageBrush brush{nullptr};
    // Maps a bucketed (larger) surface 1:1 onto the panel's top-left corner:
    // Fill stretches the whole surface to the panel, this scales it back to
    // the surface's own physical extent.
    media::ScaleTransform brushScale{nullptr};
    controls::Border tileHost{nullptr};
    xaml::FrameworkElement::Loaded_revoker loadedRevoker;
    xaml::FrameworkElement::Unloaded_revoker unloadedRevoker;
    xaml::FrameworkElement::ActualThemeChanged_revoker themeRevoker;
    media::CompositionTarget::Rendering_revoker renderRevoker;
    int32_t pixelW = 0;
    int32_t pixelH = 0;
    int32_t paintedW = 0;
    int32_t paintedH = 0;
    float lastWidth = 0.0f;
    float lastHeight = 0.0f;
    float tileOriginX = 0.0f;
    float tileOriginY = 0.0f;
    float paintedOriginX = 0.0f;
    float paintedOriginY = 0.0f;
    float tileWidth = 0.0f;
    float tileHeight = 0.0f;
    float scale = 1.0f;
    uint32_t deviceGen = 0;
    bool lastIsDark = false;
    bool dirty = false;
    bool subscribed = false;
    bool viewportTiled = false;
    bool queued = false;
    bool destroyed = false;

    void revokeAll() {
        destroyed = true;
        queued = false;
        renderRevoker.revoke();
        loadedRevoker.revoke();
        unloadedRevoker.revoke();
        themeRevoker.revoke();
    }

    void subscribe(controls::Panel const &owner) {
        if (subscribed || destroyed) return;
        subscribed = true;
        auto weak = winrt::make_weak(owner);
        std::weak_ptr<Impl> weakSelf = shared_from_this();
        loadedRevoker = owner.Loaded(winrt::auto_revoke, [weakSelf, weak](auto const &, auto const &) {
            auto self = weakSelf.lock();
            if (!self || self->destroyed) return;
            if (auto strong = weak.get()) {
                bool needsPaint = self->dirty || !self->surface
                    || (self->viewportTiled ? (!self->tileHost || self->tileHost.Background() != self->brush)
                                            : (strong.Background() != self->brush));
                if (needsPaint && !self->commands.ints.empty()) {
                    float w = self->viewportTiled ? self->tileWidth : self->lastWidth;
                    float h = self->viewportTiled ? self->tileHeight : self->lastHeight;
                    if (w > 0 && h > 0) {
                        try { self->paint(strong, w, h); } catch (...) {}
                    }
                }
            }
        });
        unloadedRevoker = owner.Unloaded(winrt::auto_revoke, [weakSelf](auto const &, auto const &) {
            auto self = weakSelf.lock();
            if (!self || self->destroyed) return;
            self->queued = false;
            self->renderRevoker.revoke();
        });
        themeRevoker = owner.ActualThemeChanged(winrt::auto_revoke, [weakSelf, weak](auto const &, auto const &) {
            auto self = weakSelf.lock();
            if (!self || self->destroyed) return;
            if (auto strong = weak.get()) {
                float w = self->viewportTiled ? self->tileWidth : self->lastWidth;
                float h = self->viewportTiled ? self->tileHeight : self->lastHeight;
                if (!self->commands.ints.empty() && w > 0 && h > 0) {
                    self->dirty = true;
                    try { self->paint(strong, w, h); } catch (...) {}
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
        // Initial paint (no surface bound yet) and viewport-tiled lazy layers
        // (which share a panel with native sibling rows that already moved in
        // ArrangeOverride, e.g. DiffView code lines) use High priority so the
        // GPU surface commits in the same DWM frame as native siblings.
        // Subsequent repaints of ordinary panels (resize drag) coalesce onto
        // CompositionTarget::Rendering (max 1 repaint per vsync).
        bool needsImmediatePaint = commands.ints.empty() || viewportTiled || !surface
            || (owner.Background() != brush);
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
                            float w = self->viewportTiled ? self->tileWidth : self->lastWidth;
                            float h = self->viewportTiled ? self->tileHeight : self->lastHeight;
                            if (self->commands.ints.empty() || (w > 0 && h > 0)) {
                                try { self->paint(strong, w, h); } catch (...) {}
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
                float w = self->viewportTiled ? self->tileWidth : self->lastWidth;
                float h = self->viewportTiled ? self->tileHeight : self->lastHeight;
                if (self->commands.ints.empty() || (w > 0 && h > 0)) {
                    try { self->paint(strong, w, h); } catch (...) {}
                }
            }
        });
    }

    void detachTile(controls::Panel const &owner) {
        if (!tileHost) return;
        uint32_t idx = 0;
        if (owner.Children().IndexOf(tileHost, idx)) {
            owner.Children().RemoveAt(idx);
        }
        tileHost.Background(nullptr);
        tileHost = nullptr;
    }

    void ensureTileAttached(controls::Panel const &owner) {
        if (!tileHost) {
            tileHost = controls::Border();
            tileHost.IsHitTestVisible(false);
            tileHost.UseLayoutRounding(false);
        }
        uint32_t idx = 0;
        if (!owner.Children().IndexOf(tileHost, idx)) {
            owner.Children().InsertAt(0, tileHost);
        }
    }

    void paint(controls::Panel const &owner, float width, float height) {
        if (!viewportTiled && tileHost) {
            detachTile(owner);
        }
        float paintW = viewportTiled ? tileWidth : width;
        float paintH = viewportTiled ? tileHeight : height;
        float originX = viewportTiled ? tileOriginX : 0.0f;
        float originY = viewportTiled ? tileOriginY : 0.0f;
        if (commands.ints.empty() || !std::isfinite(paintW) || !std::isfinite(paintH)
            || !std::isfinite(originX) || !std::isfinite(originY) || paintW <= 0 || paintH <= 0) {
            renderRevoker.revoke();
            if (viewportTiled) {
                if (tileHost) {
                    tileHost.Background(nullptr);
                    tileHost.Visibility(xaml::Visibility::Collapsed);
                }
            } else if (brush && owner.Background() == brush) {
                owner.Background(nullptr);
            }
            surface = nullptr;
            brush = nullptr;
            brushScale = nullptr;
            pixelW = pixelH = 0;
            paintedW = paintedH = 0;
            paintedOriginX = paintedOriginY = 0.0f;
            queued = false;
            dirty = false;
            return;
        }
        lastWidth = width;
        lastHeight = height;
        subscribe(owner);

        // WinUI 3 requires a live XamlRoot before creating/binding a SurfaceImageSource;
        // off-tree panels wait until Loaded delivers a valid XamlRoot. Do not block on
        // IsLoaded(), because newly scrolled-in rows receive their first ArrangeOverride
        // before Loaded fires and must paint on the same frame as native controls.
        auto root = owner.XamlRoot();
        if (!root) {
            dirty = true;
            return;
        }

        auto &dev = gpu();
        dev.ensure();

        bool isDark = owner.ActualTheme() == xaml::ElementTheme::Dark;
        float nextScale = static_cast<float>(std::max(1.0, root.RasterizationScale()));
        int32_t nextW = std::clamp(static_cast<int32_t>(std::ceil(paintW * nextScale)), 1, 4096);
        int32_t nextH = std::clamp(static_cast<int32_t>(std::ceil(paintH * nextScale)), 1, 4096);
        // For viewport-tiled layers, bucket the backing DXGI SurfaceImageSource to
        // 256px multiples and keep it across incremental width/height changes
        // (sidebar drag, variable-height lazy scroll) so we never reallocate a
        // DXGI surface per pixel while preserving 1:1 physical pixel mapping.
        int32_t allocW = nextW;
        int32_t allocH = nextH;
        {
            // Keep the backing DXGI SurfaceImageSource across incremental size
            // changes (sidebar drag, window resize, variable-height rows): a
            // resize repaints into the existing surface instead of allocating a
            // new surface and brush for every panel at every intermediate width.
            // Tiled document layers use coarse 256px buckets; ordinary panels use
            // 64px buckets so short rows do not hold large surfaces.
            const int32_t bucket = viewportTiled ? 256 : 64;
            bool reuseSurface = surface && deviceGen == dev.generation
                && nextW <= pixelW && nextH <= pixelH
                && nextW * 2 >= pixelW && nextH * 2 >= pixelH;
            if (reuseSurface) {
                allocW = pixelW;
                allocH = pixelH;
            } else {
                allocW = std::clamp((nextW + bucket - 1) / bucket * bucket, bucket, 4096);
                allocH = std::clamp((nextH + bucket - 1) / bucket * bucket, bucket, 4096);
            }
        }
        if (viewportTiled) {
            ensureTileAttached(owner);
            tileHost.Visibility(xaml::Visibility::Visible);
            float tileDipW = static_cast<float>(allocW) / nextScale;
            float tileDipH = static_cast<float>(allocH) / nextScale;
            tileHost.Measure(winrt::Windows::Foundation::Size{tileDipW, tileDipH});
            tileHost.Arrange(winrt::Windows::Foundation::Rect{originX, originY, tileDipW, tileDipH});
        }
        auto mapSurface = [&](int32_t surfaceW, int32_t surfaceH) {
            if (viewportTiled || !brush) return;
            if (!brushScale) {
                brushScale = media::ScaleTransform();
                brush.Transform(brushScale);
            }
            double sx = (static_cast<double>(surfaceW) / nextScale) / paintW;
            double sy = (static_cast<double>(surfaceH) / nextScale) / paintH;
            if (brushScale.ScaleX() != sx) brushScale.ScaleX(sx);
            if (brushScale.ScaleY() != sy) brushScale.ScaleY(sy);
        };
        if (!dirty && surface && pixelW == allocW && pixelH == allocH
            && paintedW == nextW && paintedH == nextH && scale == nextScale
            && deviceGen == dev.generation && isDark == lastIsDark
            && (!viewportTiled || (paintedOriginX == originX && paintedOriginY == originY))) {
            mapSurface(pixelW, pixelH);
            return;
        }

        for (int attempt = 0; attempt < 2; ++attempt) {
            dev.ensure();
            auto target = surface;
            bool replacement = false;
            if (!surface || pixelW != allocW || pixelH != allocH || deviceGen != dev.generation) {
                target = imaging::SurfaceImageSource(allocW, allocH, false);
                auto native = target.as<ISurfaceImageSourceNativeWithD2D>();
                HRESULT hr = native->SetDevice(dev.d2dDevice.get());
                if (isDeviceLost(hr)) { dev.d2dDevice = nullptr; continue; }
                winrt::check_hresult(hr);
                replacement = true;
            }

            auto native = target.as<ISurfaceImageSourceNativeWithD2D>();
            RECT update{0, 0, allocW, allocH};
            winrt::com_ptr<ID2D1DeviceContext> dc;
            POINT offset{0, 0};
            HRESULT hr = native->BeginDraw(update, __uuidof(ID2D1DeviceContext), dc.put_void(), &offset);
            if (isDeviceLost(hr)) { dev.d2dDevice = nullptr; surface = nullptr; continue; }
            if (FAILED(hr)) return;

            dc->SetDpi(96.0f * nextScale, 96.0f * nextScale);
            dc->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
            if (dev.renderingParams) dc->SetTextRenderingParams(dev.renderingParams.get());
            dc->SetTransform(D2D1::Matrix3x2F::Translation(offset.x / nextScale - originX,
                                                           offset.y / nextScale - originY));
            // Clear the whole update rect (the bucketed allocation), not only the
            // painted extent, so no stale pixels remain beyond the content.
            dc->Clear(D2D1::ColorF(0, 0, 0, 0));
            dc->PushAxisAlignedClip(
                D2D1::RectF(originX, originY, originX + nextW / nextScale, originY + nextH / nextScale),
                D2D1_ANTIALIAS_MODE_ALIASED);
            replayCommands(dc.get(), commands, isDark);
            dc->PopAxisAlignedClip();
            dc = nullptr;
            hr = native->EndDraw();
            if (isDeviceLost(hr)) { dev.d2dDevice = nullptr; surface = nullptr; continue; }
            if (FAILED(hr)) return;

            // Publish the completed surface only after EndDraw succeeds, using a fresh
            // ImageBrush on replacement so the DWM compositor never reads a half-bound
            // or mutating SurfaceImageSource.
            if (viewportTiled) {
                if (replacement || !brush || tileHost.Background() != brush) {
                    media::ImageBrush painted;
                    painted.ImageSource(target);
                    painted.Stretch(media::Stretch::Fill);
                    painted.AlignmentX(media::AlignmentX::Left);
                    painted.AlignmentY(media::AlignmentY::Top);
                    tileHost.Background(painted);
                    brush = std::move(painted);
                    surface = std::move(target);
                    pixelW = allocW;
                    pixelH = allocH;
                    deviceGen = dev.generation;
                }
            } else {
                if (replacement || !brush || owner.Background() != brush) {
                    media::ImageBrush painted;
                    painted.ImageSource(target);
                    painted.Stretch(media::Stretch::Fill);
                    painted.AlignmentX(media::AlignmentX::Left);
                    painted.AlignmentY(media::AlignmentY::Top);
                    brush = std::move(painted);
                    brushScale = nullptr;
                    surface = std::move(target);
                    pixelW = allocW;
                    pixelH = allocH;
                    deviceGen = dev.generation;
                    mapSurface(pixelW, pixelH);
                    owner.Background(brush);
                } else {
                    mapSurface(pixelW, pixelH);
                }
            }
            paintedW = nextW;
            paintedH = nextH;
            paintedOriginX = originX;
            paintedOriginY = originY;
            scale = nextScale;
            lastIsDark = isDark;
            dirty = false;
            return;
        }
    }
};

DisplayLayer::DisplayLayer() : impl(std::make_shared<Impl>()) {}
DisplayLayer::~DisplayLayer() {
    if (impl) impl->revokeAll();
}

void DisplayLayer::setCommands(EncodedDisplayCommands commands, controls::Panel const &owner, bool insideArrange) {
    if (impl->viewportTiled) {
        if (!insideArrange) impl->detachTile(owner);
        impl->viewportTiled = false;
    }
    impl->commands = std::move(commands);
    impl->dirty = true;
    // Inside ArrangeOverride, ArrangeOverride calls arrange(final.Width, final.Height)
    // immediately after callbacks.arrange returns — painting here at the old ActualSize
    // would allocate and render every resized panel twice per frame.
    if (insideArrange) return;
    if (impl->commands.ints.empty() || (impl->lastWidth > 0 && impl->lastHeight > 0)) {
        impl->paint(owner, impl->lastWidth, impl->lastHeight);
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
    impl->dirty = true;
    if (insideArrange) return;
    if (tileW > 0 && tileH > 0) {
        impl->paint(owner, tileW, tileH);
    }
}

xaml::UIElement DisplayLayer::tileElement() const {
    return impl->tileHost;
}

void DisplayLayer::arrange(controls::Panel const &owner, float width, float height) {
    try {
        impl->lastWidth = width;
        impl->lastHeight = height;
        if (impl->viewportTiled && impl->tileHost && impl->tileWidth > 0 && impl->tileHeight > 0) {
            // Keep tileHost at the origin where its CURRENT surface was actually
            // painted so scrolling never shifts stale pixels by 1 frame ahead of
            // native sibling rows (e.g. DiffView line numbers/backgrounds vs code).
            float tileDipW = (impl->pixelW > 0 && impl->scale > 0)
                ? static_cast<float>(impl->pixelW) / impl->scale : impl->tileWidth;
            float tileDipH = (impl->pixelH > 0 && impl->scale > 0)
                ? static_cast<float>(impl->pixelH) / impl->scale : impl->tileHeight;
            float arrangeX = impl->surface ? impl->paintedOriginX : impl->tileOriginX;
            float arrangeY = impl->surface ? impl->paintedOriginY : impl->tileOriginY;
            impl->tileHost.Measure(winrt::Windows::Foundation::Size{tileDipW, tileDipH});
            impl->tileHost.Arrange(winrt::Windows::Foundation::Rect{
                arrangeX, arrangeY, tileDipW, tileDipH});
        } else if (!impl->viewportTiled && impl->brushScale && impl->pixelW > 0 && impl->pixelH > 0
                   && impl->scale > 0 && width > 0 && height > 0) {
            // Keep the existing SurfaceImageSource mapped 1:1 to physical pixels
            // immediately during resize/sidebar drag so Stretch::Fill never
            // stretches or squishes the previous frame's text before repaint.
            double sx = (static_cast<double>(impl->pixelW) / impl->scale) / width;
            double sy = (static_cast<double>(impl->pixelH) / impl->scale) / height;
            if (impl->brushScale.ScaleX() != sx) impl->brushScale.ScaleX(sx);
            if (impl->brushScale.ScaleY() != sy) impl->brushScale.ScaleY(sy);
        }
        impl->schedulePaint(owner);
    } catch (...) {
        report("arranging a panel's GPU display layer");
    }
}

void DisplayLayer::clear(controls::Panel const &owner) {
    impl->renderRevoker.revoke();
    impl->commands = {};
    if (impl->viewportTiled) {
        impl->detachTile(owner);
        impl->viewportTiled = false;
    }
    impl->paint(owner, 0, 0);
}

bool DisplayLayer::isEmpty() const {
    return impl->commands.ints.empty();
}

extern "C" void swiftomniui_winui_dwrite_measure(
    char const *utf8, char const *family, double fontSize, int32_t weight, bool italic,
    int32_t lineLimit, double lineSpacing, double lineHeight,
    double maxWidth, double maxHeight, double *sizeOut
) {
    try {
        if (!sizeOut) return;
        sizeOut[0] = 0;
        sizeOut[1] = 0;
        auto &dev = gpu();
        dev.ensure();
        auto wide = text(utf8);
        std::wstring fam = (family && *family) ? std::wstring(text(family)) : dev.defaultFamily;
        auto fmt = dev.makeTextFormat(fam, static_cast<float>(fontSize), weight, italic, 0, lineLimit == 1, false);
        if (!fmt) return;
        float w = (std::isfinite(maxWidth) && maxWidth > 0) ? static_cast<float>(maxWidth) : 1000000.0f;
        float h = (std::isfinite(maxHeight) && maxHeight > 0) ? static_cast<float>(maxHeight) : 1000000.0f;
        winrt::com_ptr<IDWriteTextLayout> layout;
        winrt::check_hresult(dev.dwrite->CreateTextLayout(
            wide.c_str(), static_cast<UINT32>(wide.size()), fmt.get(), w, h, layout.put()));
        if (lineHeight > 0) {
            layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM,
                                   static_cast<float>(lineHeight), static_cast<float>(lineHeight * 0.8));
        } else if (lineSpacing > 0) {
            DWRITE_TEXT_METRICS m{};
            if (SUCCEEDED(layout->GetMetrics(&m)) && m.lineCount > 1) {
                float single = m.height / static_cast<float>(m.lineCount);
                float advance = single + static_cast<float>(lineSpacing);
                layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, advance, advance * 0.8f);
            }
        }
        DWRITE_TEXT_METRICS metrics{};
        winrt::check_hresult(layout->GetMetrics(&metrics));
        double measuredW = std::ceil(metrics.widthIncludingTrailingWhitespace);
        double measuredH = std::ceil(metrics.height);
        if (lineLimit > 0 && static_cast<int32_t>(metrics.lineCount) > lineLimit) {
            std::vector<DWRITE_LINE_METRICS> lines(metrics.lineCount);
            UINT32 actualLines = 0;
            if (SUCCEEDED(layout->GetLineMetrics(lines.data(), metrics.lineCount, &actualLines))) {
                double hSum = 0;
                for (int32_t i = 0; i < std::min<int32_t>(lineLimit, static_cast<int32_t>(actualLines)); ++i) {
                    hSum += lines[i].height;
                }
                measuredH = std::ceil(hSum);
            }
        }
        if (std::isfinite(maxWidth) && maxWidth > 0 && measuredW > maxWidth) {
            measuredW = maxWidth;
        }
        sizeOut[0] = measuredW;
        sizeOut[1] = measuredH;
    } catch (...) {
        report("measuring text with DirectWrite");
    }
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
        int32_t count = std::min<int32_t>(static_cast<int32_t>(wide.size()), utf16Capacity);
        if (count <= 0) return 0;
        std::wstring fam = (family && *family) ? std::wstring(text(family)) : dev.defaultFamily;
        auto fmt = dev.makeTextFormat(fam, static_cast<float>(fontSize), weight, italic, alignment, lineLimit == 1, false);
        if (!fmt) return 0;
        float w = (std::isfinite(maxWidth) && maxWidth > 0) ? static_cast<float>(maxWidth) : 1000000.0f;
        float h = (std::isfinite(maxHeight) && maxHeight > 0) ? static_cast<float>(maxHeight) : 1000000.0f;
        winrt::com_ptr<IDWriteTextLayout> layout;
        winrt::check_hresult(dev.dwrite->CreateTextLayout(
            wide.c_str(), static_cast<UINT32>(wide.size()), fmt.get(), w, h, layout.put()));
        if (lineHeight > 0) {
            layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM,
                                   static_cast<float>(lineHeight), static_cast<float>(lineHeight * 0.8));
        } else if (lineSpacing > 0) {
            DWRITE_TEXT_METRICS m{};
            if (SUCCEEDED(layout->GetMetrics(&m)) && m.lineCount > 1) {
                float single = m.height / static_cast<float>(m.lineCount);
                float advance = single + static_cast<float>(lineSpacing);
                layout->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, advance, advance * 0.8f);
            }
        }
        // O(lines) HitTestTextPosition + O(N) GetLineMetrics + GetClusterMetrics
        // instead of O(N^2) per-character HitTestTextRange COM calls.
        UINT32 lineCount = 0;
        layout->GetLineMetrics(nullptr, 0, &lineCount);
        UINT32 clusterCount = 0;
        layout->GetClusterMetrics(nullptr, 0, &clusterCount);
        if (lineCount == 0 || clusterCount == 0) return 0;

        std::vector<DWRITE_LINE_METRICS> lines(lineCount);
        std::vector<DWRITE_CLUSTER_METRICS> clusters(clusterCount);
        if (FAILED(layout->GetLineMetrics(lines.data(), lineCount, &lineCount))
            || FAILED(layout->GetClusterMetrics(clusters.data(), clusterCount, &clusterCount))) {
            return 0;
        }

        int32_t outIdx = 0;
        UINT32 clusterIdx = 0;
        UINT32 textPos = 0;
        float lineY = 0.0f;
        for (UINT32 l = 0; l < lineCount && outIdx < count; ++l) {
            auto const &line = lines[l];
            float x = 0.0f;
            float hitY = lineY;
            if (alignment != 0 && line.length > 0) {
                DWRITE_HIT_TEST_METRICS posMetrics{};
                if (SUCCEEDED(layout->HitTestTextPosition(textPos, FALSE, &x, &hitY, &posMetrics))) {
                    x = posMetrics.left;
                }
            }
            UINT32 lineRemaining = line.length;
            while (lineRemaining > 0 && clusterIdx < clusterCount && outIdx < count) {
                auto const &cluster = clusters[clusterIdx++];
                UINT32 clen = std::max<UINT32>(1, cluster.length);
                float charW = cluster.width / static_cast<float>(clen);
                for (UINT32 j = 0; j < clen && outIdx < count; ++j) {
                    rectsOut[outIdx * 4 + 0] = x + charW * static_cast<float>(j);
                    rectsOut[outIdx * 4 + 1] = lineY;
                    rectsOut[outIdx * 4 + 2] = charW;
                    rectsOut[outIdx * 4 + 3] = line.height;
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
    } catch (...) {
        report("reading DirectWrite text selection geometry");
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
