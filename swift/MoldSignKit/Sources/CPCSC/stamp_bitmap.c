#ifdef __linux__
#include "cpcsc.h"
#include <dlfcn.h>
#include <pthread.h>
#include <string.h>

// GdkPixbuf is already present on GNOME. A headless CLI can still use vector
// stamps on systems without a desktop stack. Keep the DSO loaded for registered GTypes.
#define PIXBUF_SYMBOLS(X) \
    X(void *, gdk_pixbuf_loader_new_with_type, (const char *, void **)) \
    X(int, gdk_pixbuf_loader_write, (void *, const unsigned char *, size_t, void **)) \
    X(int, gdk_pixbuf_loader_close, (void *, void **)) \
    X(void, gdk_pixbuf_loader_set_size, (void *, int, int)) \
    X(void *, gdk_pixbuf_loader_get_pixbuf, (void *)) \
    X(void *, gdk_pixbuf_apply_embedded_orientation, (void *)) \
    X(int, gdk_pixbuf_get_width, (const void *)) \
    X(int, gdk_pixbuf_get_height, (const void *)) \
    X(int, gdk_pixbuf_get_rowstride, (const void *)) \
    X(int, gdk_pixbuf_get_n_channels, (const void *)) \
    X(const unsigned char *, gdk_pixbuf_read_pixels, (const void *)) \
    X(int, gdk_pixbuf_save_to_bufferv, (void *, char **, size_t *, const char *, char **, char **, void **)) \
    X(unsigned long, g_signal_connect_data, (void *, const char *, void (*)(void), void *, void *, int)) \
    X(void, g_object_unref, (void *)) \
    X(void, g_free, (void *))

#define DECLARE(type, name, params) static type (*name) params;
PIXBUF_SYMBOLS(DECLARE)
static pthread_once_t once = PTHREAD_ONCE_INIT;
static int available;

static void load_pixbuf(void) {
    void *lib = dlopen("libgdk_pixbuf-2.0.so.0", RTLD_NOW | RTLD_LOCAL);
    if (!lib) return;
#define RESOLVE(type, name, params) if (!(name = dlsym(lib, #name))) return;
    PIXBUF_SYMBOLS(RESOLVE)
    available = 1;
}

typedef struct { int limit; int accepted; } StampSize;

// The signal runs before allocating the output. Never let file dimensions
// determine an unbounded allocation, even if the decoder can downsample.
static void prepare(void *loader, int width, int height, StampSize *size) {
    if (width <= 0 || height <= 0 || width > 8192 || height > 8192 || width * height > 16000000) {
        gdk_pixbuf_loader_set_size(loader, 1, 1);
        return;
    }
    size->accepted = 1;
    int side = width > height ? width : height;
    if (side <= size->limit) return;
    int w = (width * size->limit + side / 2) / side;
    int h = (height * size->limit + side / 2) / side;
    gdk_pixbuf_loader_set_size(loader, w ? w : 1, h ? h : 1);
}

// The caller verifies the PNG/JPEG signature, PNG chunks and CRCs first.
// Pin the decoder to that format. Never pass a path or select an arbitrary loader.
int c_stamp_bitmap(const uint8_t *input, size_t count, int side, uint8_t *rgba,
                   int *width, int *height, uint8_t *png, size_t *png_length) {
    if (!input || !count || !rgba || !png || !width || !height || !png_length || side < 1 || side > 300) return 0;
    pthread_once(&once, load_pixbuf);
    if (!available) return 0;
    void *loader = gdk_pixbuf_loader_new_with_type(input[0] == 137 ? "png" : "jpeg", NULL);
    if (!loader) return 0;
    StampSize size = {side, 0};
    g_signal_connect_data(loader, "size-prepared", (void (*)(void))prepare, &size, NULL, 0);
    int written = gdk_pixbuf_loader_write(loader, input, count, NULL);
    int closed = gdk_pixbuf_loader_close(loader, NULL);
    void *decoded = written && closed && size.accepted ? gdk_pixbuf_loader_get_pixbuf(loader) : NULL;
    void *image = decoded ? gdk_pixbuf_apply_embedded_orientation(decoded) : NULL;
    g_object_unref(loader);
    if (!image) return 0;
    int ok = 0;
    char *encoded = NULL;
    size_t length = 0;
    int w = gdk_pixbuf_get_width(image), h = gdk_pixbuf_get_height(image);
    int channels = gdk_pixbuf_get_n_channels(image), stride = gdk_pixbuf_get_rowstride(image);
    const unsigned char *pixels = gdk_pixbuf_read_pixels(image);
    if (!pixels || w <= 0 || w > side || h <= 0 || h > side ||
        (channels != 3 && channels != 4) || stride < w * channels) goto done;
    if (!gdk_pixbuf_save_to_bufferv(image, &encoded, &length, "png", NULL, NULL, NULL) ||
        !encoded || length > *png_length) goto done;
    memcpy(png, encoded, length);
    *png_length = length;
    *width = w;
    *height = h;
    for (int y = 0; y < h; ++y) {
        const unsigned char *pixel = pixels + (size_t)y * stride;
        for (int x = 0; x < w; ++x, pixel += channels) {
            memcpy(rgba, pixel, 3);
            rgba[3] = channels == 4 ? pixel[3] : 255;
            rgba += 4;
        }
    }
    ok = 1;
done:
    g_free(encoded);
    g_object_unref(image);
    return ok;
}
#endif
