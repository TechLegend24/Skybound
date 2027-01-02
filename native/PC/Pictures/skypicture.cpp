#include "skypicture.h"
#include <stdlib.h>
#include <string.h>

// Pictures come off the network, so anything absurdly large is turned away before memory is set aside for it.
static bool sensible(unsigned w, unsigned h) { return w > 0 && h > 0 && w <= 16384 && h <= 16384 && (size_t)w * h <= (size_t)1 << 26; }
void sky_picture_free(uint8_t *pixels) { free(pixels); }

#ifdef _WIN32
#include <windows.h>
#include <wincodec.h>
template <class T> struct Held { T *it = nullptr; ~Held() { if (it) it->Release(); } };

uint8_t *sky_picture_read(const uint8_t *data, size_t length, int *width, int *height) {
    static thread_local bool ready = (CoInitializeEx(nullptr, COINIT_MULTITHREADED), true);
    (void)ready;
    if (length > 0x7fffffff) return nullptr;
    Held<IWICImagingFactory> factory; Held<IWICStream> stream; Held<IWICBitmapDecoder> decoder; Held<IWICBitmapFrameDecode> frame; Held<IWICFormatConverter> converter;
    UINT w = 0, h = 0;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory.it))) || FAILED(factory.it->CreateStream(&stream.it)) ||
        FAILED(stream.it->InitializeFromMemory((BYTE *)data, (DWORD)length)) || FAILED(factory.it->CreateDecoderFromStream(stream.it, nullptr, WICDecodeMetadataCacheOnDemand, &decoder.it)) ||
        FAILED(decoder.it->GetFrame(0, &frame.it)) || FAILED(factory.it->CreateFormatConverter(&converter.it)) ||
        FAILED(converter.it->Initialize(frame.it, GUID_WICPixelFormat32bppRGBA, WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom)) ||
        FAILED(converter.it->GetSize(&w, &h)) || !sensible(w, h)) return nullptr;
    uint8_t *out = (uint8_t *)malloc((size_t)w * h * 4);
    if (!out || FAILED(converter.it->CopyPixels(nullptr, w * 4, w * h * 4, out))) { free(out); return nullptr; }
    *width = (int)w; *height = (int)h;
    return out;
}
#else
#include <png.h>
#include <turbojpeg.h>

static uint8_t *read_png(const uint8_t *data, size_t length, int *width, int *height) {
    png_image image;
    memset(&image, 0, sizeof image);
    image.version = PNG_IMAGE_VERSION;
    if (!png_image_begin_read_from_memory(&image, data, length)) return nullptr;
    image.format = PNG_FORMAT_RGBA;
    uint8_t *out = sensible(image.width, image.height) ? (uint8_t *)malloc(PNG_IMAGE_SIZE(image)) : nullptr;
    if (!out || !png_image_finish_read(&image, nullptr, out, 0, nullptr)) { png_image_free(&image); free(out); return nullptr; }
    *width = (int)image.width; *height = (int)image.height;
    return out;
}

static uint8_t *read_jpeg(const uint8_t *data, size_t length, int *width, int *height) {
    tjhandle tj = tjInitDecompress();
    if (!tj) return nullptr;
    int w = 0, h = 0, sampling = 0, space = 0;
    uint8_t *out = nullptr;
    if (!tjDecompressHeader3(tj, data, length, &w, &h, &sampling, &space) && sensible(w, h)) {
        out = (uint8_t *)malloc((size_t)w * h * 4);
        // A warning, such as a cut-off end, still leaves a picture, as it does on Apple's.
        if (out && tjDecompress2(tj, data, length, out, w, 0, h, TJPF_RGBA, TJFLAG_ACCURATEDCT) && tjGetErrorCode(tj) != TJERR_WARNING) { free(out); out = nullptr; }
    }
    tjDestroy(tj);
    if (out) { *width = w; *height = h; }
    return out;
}

uint8_t *sky_picture_read(const uint8_t *data, size_t length, int *width, int *height) {
    if (length >= 8 && !memcmp(data, "\x89PNG\r\n\x1a\n", 8)) return read_png(data, length, width, height);
    if (length >= 3 && data[0] == 0xff && data[1] == 0xd8) return read_jpeg(data, length, width, height);
    return nullptr;
}
#endif
