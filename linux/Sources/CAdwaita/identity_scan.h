#pragma once
#include <adwaita.h>
#include <dlfcn.h>

// Optional local OCR. No subprocess receives a file name or the text on the card.
// Limit both compressed input and the pixel buffer before allocating a full image.
static inline void esb_scan_size(GdkPixbufLoader *loader, int w, int h, gpointer valid) {
    if (w <= 0 || h <= 0 || w > 12000 || h > 12000 || (gint64)w * h > 50000000) {
        *(gboolean *)valid = FALSE;
        gdk_pixbuf_loader_set_size(loader, 1, 1);
    } else if (MAX(w,h) > 2400) {
        int dim = MAX(w,h);
        gdk_pixbuf_loader_set_size(loader, MAX(1, w*2400/dim), MAX(1, h*2400/dim));
    }
}
static inline char *esb_scan_printed(const guint8 *input, gsize length, int *available, gboolean can) {
    if (!input || length < 8 || length > 16*1024*1024) return NULL;
    const char *type = (input[0]==0xff && input[1]==0xd8) ? "jpeg" :
                       (memcmp(input,"\x89PNG\r\n\x1a\n",8)==0 ? "png" : NULL);
    if (!type) return NULL;
    GdkPixbufLoader *loader = gdk_pixbuf_loader_new_with_type(type, NULL);
    if (!loader) return NULL;
    gboolean valid = TRUE;
    g_signal_connect(loader,"size-prepared",G_CALLBACK(esb_scan_size),&valid);
    gboolean ok = gdk_pixbuf_loader_write(loader, input, length, NULL);
    GdkPixbuf *pixels = NULL;
    if (gdk_pixbuf_loader_close(loader, NULL) && ok && valid) {
        GdkPixbuf *src = gdk_pixbuf_loader_get_pixbuf(loader);
        if (src) pixels = gdk_pixbuf_apply_embedded_orientation(src);
    }
    g_object_unref(loader);
    if (!pixels) return NULL;

    *available = 0;
    void *lib = dlopen("libtesseract.so.5", RTLD_LOCAL | RTLD_LAZY);
    if (!lib) lib = dlopen("libtesseract.so.5.5", RTLD_LOCAL | RTLD_LAZY); // Fedora
    if (!lib) { g_object_unref(pixels); return NULL; }
    char *result = NULL;
#define ESB_TESS(name, ret, params) ret (*name) params = dlsym(lib, #name); if (!name) goto done
    ESB_TESS(TessBaseAPICreate, void *, (void));
    ESB_TESS(TessBaseAPIDelete, void, (void *));
    ESB_TESS(TessBaseAPIInit3, int, (void *,const char *,const char *));
    ESB_TESS(TessBaseAPISetVariable, int, (void *,const char *,const char *));
    ESB_TESS(TessBaseAPISetPageSegMode, void, (void *,int));
    ESB_TESS(TessBaseAPISetImage, void, (void *,const unsigned char *,int,int,int,int));
    ESB_TESS(TessBaseAPIGetUTF8Text, char *, (void *));
    ESB_TESS(TessDeleteText, void, (char *));
#undef ESB_TESS
    void *api = TessBaseAPICreate();
    if (!api) goto done;
    if (TessBaseAPIInit3(api, NULL, "eng") == 0) {
        *available = 1;
        if (!can) TessBaseAPISetVariable(api,"tessedit_char_whitelist","ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789<");
        TessBaseAPISetPageSegMode(api, can ? 11 : 6);
        int w=gdk_pixbuf_get_width(pixels), h=gdk_pixbuf_get_height(pixels);
        int stride=gdk_pixbuf_get_rowstride(pixels), y=can ? 0 : h/2;
        // Try the lower half first, then the whole frame for tighter crops.
        for (int attempt=0; attempt < (can ? 1 : 2); ++attempt, y=0) {
            TessBaseAPISetImage(api,gdk_pixbuf_read_pixels(pixels)+y*stride,w,h-y,
                                gdk_pixbuf_get_n_channels(pixels),stride);
            char *recognized = TessBaseAPIGetUTF8Text(api);
            if (recognized) {
                if (strlen(recognized) <= 4096) {
                    char *both = g_strconcat(result ? result : "", "\n", recognized, NULL);
                    g_free(result);
                    result = both;
                }
                TessDeleteText(recognized);
            }
        }
    }
    TessBaseAPIDelete(api);
done:
    g_object_unref(pixels);
    dlclose(lib);
    return result;
}
