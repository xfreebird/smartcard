#ifndef MOLDSIGN_PORTRAIT_H
#define MOLDSIGN_PORTRAIT_H
#include <gtk/gtk.h>
#include <dlfcn.h>

// JPEG 2000 isn't available through GTK on every desktop. Use the optional
// system OpenJPEG library when its headers are present. Never write a temp file.
#if __has_include(<openjpeg-2.5/openjpeg.h>)
#include <openjpeg-2.5/openjpeg.h>
#elif __has_include(<openjpeg-2.4/openjpeg.h>)
#include <openjpeg-2.4/openjpeg.h>
#endif

#ifdef OPENJPEG_H
typedef struct {
    const unsigned char *data;
    size_t size;
    size_t offset;
} MsPortrait;

static inline OPJ_SIZE_T ms_read_portrait(void *out, OPJ_SIZE_T size, void *data) {
    MsPortrait *file = data;
    size = MIN(size, file->size - file->offset);
    if (size == 0) return (OPJ_SIZE_T)-1;
    memcpy(out, file->data + file->offset, size);
    file->offset += size;
    return size;
}

static inline OPJ_OFF_T ms_skip_portrait(OPJ_OFF_T delta, void *data) {
    MsPortrait *file = data;
    if (delta < -(OPJ_OFF_T)file->offset || delta > (OPJ_OFF_T)(file->size - file->offset)) return -1;
    file->offset += delta;
    return delta;
}

static inline OPJ_BOOL ms_seek_portrait(OPJ_OFF_T offset, void *data) {
    MsPortrait *file = data;
    if (offset < 0 || offset > (OPJ_OFF_T)file->size) return OPJ_FALSE;
    file->offset = offset;
    return OPJ_TRUE;
}

static inline GdkTexture *ms_jp2_texture(const unsigned char *data, size_t count) {
    void *lib = dlopen("libopenjp2.so.7", RTLD_NOW | RTLD_LOCAL);
    if (!lib) return NULL;
#define MS_OPJ(f) __typeof__(&opj_##f) f = dlsym(lib, "opj_" #f); if (!f) { dlclose(lib); return NULL; }
    MS_OPJ(create_decompress)
    MS_OPJ(set_default_decoder_parameters)
    MS_OPJ(setup_decoder)
    MS_OPJ(stream_default_create)
    MS_OPJ(stream_set_user_data)
    MS_OPJ(stream_set_user_data_length)
    MS_OPJ(stream_set_read_function)
    MS_OPJ(stream_set_skip_function)
    MS_OPJ(stream_set_seek_function)
    MS_OPJ(read_header)
    MS_OPJ(decode)
    MS_OPJ(image_destroy)
    MS_OPJ(stream_destroy)
    MS_OPJ(destroy_codec)
#undef MS_OPJ
    GdkTexture *texture = NULL;
    opj_codec_t *codec = create_decompress(data[0] == 0xff ? OPJ_CODEC_J2K : OPJ_CODEC_JP2);
    opj_stream_t *stream = stream_default_create(OPJ_TRUE);
    opj_image_t *image = NULL;
    if (!codec || !stream) goto done;
    MsPortrait memory = { data, count, 0 };
    stream_set_user_data(stream, &memory, NULL);
    stream_set_user_data_length(stream, count);
    stream_set_read_function(stream, ms_read_portrait);
    stream_set_skip_function(stream, ms_skip_portrait);
    stream_set_seek_function(stream, ms_seek_portrait);
    opj_dparameters_t parameters;
    set_default_decoder_parameters(&parameters);
    if (!setup_decoder(codec, &parameters) || !read_header(stream, codec, &image) || !image) goto done;
    unsigned int width = image->x1 - image->x0, height = image->y1 - image->y0;
    if (!width || !height || width > 4096 || height > 4096 || image->numcomps > 4) goto done;
    if (!decode(codec, stream, image) || (image->numcomps != 1 && image->numcomps != 3)) goto done;
    for (unsigned c = 0; c < image->numcomps; c++) {
        const opj_image_comp_t *part = image->comps + c;
        if (!part->data || !part->w || !part->h || part->w > width || part->h > height ||
            part->sgnd || part->prec != 8) goto done;
    }
    unsigned char *rgb = g_malloc((size_t)width * height * 3);
    for (unsigned y = 0; y < height; y++) for (unsigned x = 0; x < width; x++) {
        int v[3];
        for (unsigned c = 0; c < 3; c++) {
            const opj_image_comp_t *part = image->comps + (c % image->numcomps);
            v[c] = part->data[(y * part->h / height) * part->w + x * part->w / width];
        }
        unsigned char *p = rgb + (y * width + x) * 3;
        if (image->color_space == OPJ_CLRSPC_SYCC && image->numcomps == 3) {
            p[0] = CLAMP(v[0] + 1.402 * (v[2] - 128), 0, 255);
            p[1] = CLAMP(v[0] - 0.344136 * (v[1] - 128) - 0.714136 * (v[2] - 128), 0, 255);
            p[2] = CLAMP(v[0] + 1.772 * (v[1] - 128), 0, 255);
        } else for (unsigned c = 0; c < 3; c++) p[c] = CLAMP(v[c], 0, 255);
    }
    GBytes *pixels = g_bytes_new_take(rgb, (size_t)width * height * 3);
    texture = gdk_memory_texture_new(width, height, GDK_MEMORY_R8G8B8, pixels, width * 3);
    g_bytes_unref(pixels);
done:
    if (image) image_destroy(image);
    if (stream) stream_destroy(stream);
    if (codec) destroy_codec(codec);
    dlclose(lib);
    return texture;
}
#endif

static inline GdkTexture *ms_portrait_texture(const unsigned char *data, size_t count) {
    if (!data || count < 4 || count > 262144) return NULL;
    GBytes *bytes = g_bytes_new(data, count);
    GdkTexture *texture = gdk_texture_new_from_bytes(bytes, NULL);
    g_bytes_unref(bytes);
#ifdef OPENJPEG_H
    if (!texture && (data[0] == 0 || (data[0] == 0xff && data[1] == 0x4f)))
        texture = ms_jp2_texture(data, count);
#endif
    return texture;
}
#endif
