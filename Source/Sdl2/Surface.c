// Pictures in memory: 8 bits with a palette, or 32 bits with color masks.
// Blits copy: alpha blending and color keys are not supported.
#include "Sdl2.h"

enum { SDL_PREALLOC = 1 };

static void set_masks(SDL_PixelFormat *format, const uint32_t masks[4]) {
    for (int i = 0; i < 4; i++) {
        format->masks[i] = masks[i];
        format->shifts[i] = masks[i] ? (uint8_t)__builtin_ctz(masks[i]) : 0;
        format->losses[i] = (uint8_t)(8 - __builtin_popcount(masks[i]));
    }
}

EXPORT void SDL_FreeSurface(SDL_Surface *surface) {
    if (!surface || --surface->refcount > 0) return;
    if (surface->format->palette) {
        free(surface->format->palette->colors);
        free(surface->format->palette);
    }
    free(surface->format);
    if (!(surface->flags & SDL_PREALLOC)) free(surface->pixels);
    free(surface);
}

static SDL_Surface *create(void *pixels, int own_pixels, int w, int h, int depth, int pitch,
                           const uint32_t masks[4]) {
    if ((depth != 8 && depth != 32) || w < 0 || h < 0) {
        set_error("Idunn supports only surfaces with 8 or 32 bits");
        return NULL;
    }
    SDL_Surface *surface = calloc(1, sizeof *surface);
    SDL_PixelFormat *format = calloc(1, sizeof *format);
    if (!surface || !format) goto no_memory;
    surface->format = format;
    surface->refcount = format->refcount = 1;
    surface->w = surface->clip_rect.w = w;
    surface->h = surface->clip_rect.h = h;
    format->BitsPerPixel = (uint8_t)depth;
    format->BytesPerPixel = (uint8_t)(depth / 8);
    if (depth == 8) {
        format->format = FORMAT_INDEX8;
        format->palette = calloc(1, sizeof *format->palette);
        if (!format->palette) goto no_memory;
        format->palette->ncolors = 256;
        format->palette->version = 1;
        format->palette->refcount = 1;
        format->palette->colors = malloc(256 * sizeof(SDL_Color));
        if (!format->palette->colors) goto no_memory;
        memset(format->palette->colors, 0xff, 256 * sizeof(SDL_Color));
    } else {
        static const uint32_t standard[4] = {0xff0000, 0xff00, 0xff, 0};
        set_masks(format, masks[0] | masks[1] | masks[2] ? masks : standard);
        if (format->masks[0] == 0xff0000 && format->masks[3]) format->format = FORMAT_ARGB8888;
    }
    if (own_pixels) {
        surface->pitch = (w * format->BytesPerPixel + 3) & ~3;
        surface->pixels = calloc((size_t)h + 1, (size_t)surface->pitch);
        if (!surface->pixels) goto no_memory;
    } else {
        surface->flags = SDL_PREALLOC;
        surface->pitch = pitch;
        surface->pixels = pixels;
    }
    return surface;

no_memory:
    if (surface && surface->format) {
        SDL_FreeSurface(surface);
    } else {
        free(surface);
        free(format);
    }
    set_error("out of memory");
    return NULL;
}

EXPORT SDL_Surface *SDL_CreateRGBSurface(uint32_t flags, int w, int h, int depth, uint32_t red,
                                         uint32_t green, uint32_t blue, uint32_t alpha) {
    (void)flags;
    return create(NULL, 1, w, h, depth, 0, (const uint32_t[4]){red, green, blue, alpha});
}

EXPORT SDL_Surface *SDL_CreateRGBSurfaceFrom(void *pixels, int w, int h, int depth, int pitch,
                                             uint32_t red, uint32_t green, uint32_t blue,
                                             uint32_t alpha) {
    return create(pixels, 0, w, h, depth, pitch, (const uint32_t[4]){red, green, blue, alpha});
}

EXPORT SDL_Surface *SDL_CreateRGBSurfaceWithFormatFrom(void *pixels, int w, int h, int depth,
                                                       int pitch, uint32_t format) {
    (void)depth; // the format has it
    static const uint32_t argb[4] = {0xff0000, 0xff00, 0xff, 0xff000000};
    if (format != FORMAT_ARGB8888 && format != FORMAT_INDEX8) {
        set_error("Idunn does not support this surface format yet");
        return NULL;
    }
    return create(pixels, 0, w, h, format == FORMAT_INDEX8 ? 8 : 32, pitch, argb);
}

EXPORT int SDL_LockSurface(SDL_Surface *surface) {
    (void)surface;
    return 0;
}
EXPORT void SDL_UnlockSurface(SDL_Surface *surface) { (void)surface; }

EXPORT int SDL_SetPaletteColors(SDL_Palette *palette, const SDL_Color *colors, int first,
                                int count) {
    if (!palette || first < 0 || count < 0 || first >= palette->ncolors) {
        return set_error("colors outside the palette");
    }
    int fits = count <= palette->ncolors - first;
    if (!fits) count = palette->ncolors - first;
    if (colors != palette->colors + first) {
        memcpy(palette->colors + first, colors, (size_t)count * sizeof *colors);
    }
    palette->version++;
    return fits ? 0 : -1;
}

// Cut `area` to 0..w and 0..h.
static SDL_Rect cut(const SDL_Rect *area, int w, int h) {
    if (!area) return (SDL_Rect){0, 0, w, h};
    long left = area->x < 0 ? 0 : area->x, top = area->y < 0 ? 0 : area->y;
    long right = (long)area->x + area->w, bottom = (long)area->y + area->h;
    if (right > w) right = w;
    if (bottom > h) bottom = h;
    if (right <= left || bottom <= top) return (SDL_Rect){0, 0, 0, 0};
    return (SDL_Rect){(int)left, (int)top, (int)(right - left), (int)(bottom - top)};
}

static char *pixel(const SDL_Surface *surface, int x, int y) {
    return (char *)surface->pixels + (long)y * surface->pitch +
           (long)x * surface->format->BytesPerPixel;
}

EXPORT int SDL_FillRect(SDL_Surface *surface, const SDL_Rect *area, uint32_t color) {
    if (!surface) return set_error("no surface");
    SDL_Rect fill = cut(area, surface->w, surface->h);
    for (int y = fill.y; y < fill.y + fill.h; y++) {
        char *row = pixel(surface, fill.x, y);
        if (surface->format->BytesPerPixel == 1) {
            memset(row, (int)color, (size_t)fill.w);
        } else {
            for (int x = 0; x < fill.w; x++) ((uint32_t *)row)[x] = color;
        }
    }
    return 0;
}

// One channel of a pixel as 0 to 255.
static uint32_t channel(const SDL_PixelFormat *format, uint32_t value, int index) {
    return (value & format->masks[index]) >> format->shifts[index] << format->losses[index];
}

void read_argb(const SDL_Surface *from, int x, int y, int count, uint32_t *to) {
    const SDL_PixelFormat *format = from->format;
    if (format->palette) {
        const uint8_t *row = (const uint8_t *)pixel(from, x, y);
        const SDL_Color *colors = format->palette->colors;
        for (int i = 0; i < count; i++) {
            SDL_Color color = colors[row[i]];
            to[i] = 0xff000000 | (uint32_t)color.r << 16 | (uint32_t)color.g << 8 | color.b;
        }
        return;
    }
    const uint32_t *row = (const uint32_t *)pixel(from, x, y);
    for (int i = 0; i < count; i++) {
        uint32_t alpha = format->masks[3] ? channel(format, row[i], 3) : 255;
        to[i] = alpha << 24 | channel(format, row[i], 0) << 16 | channel(format, row[i], 1) << 8 |
                channel(format, row[i], 2);
    }
}

// Copy an area that is inside both surfaces.
EXPORT int SDL_LowerBlit(SDL_Surface *from, SDL_Rect *from_area, SDL_Surface *to,
                         SDL_Rect *to_area) {
    if (!from || !to || !from->pixels || !to->pixels) return set_error("no surface");
    SDL_Rect source = cut(from_area, from->w, from->h);
    SDL_Rect target = cut(to_area, to->w, to->h);
    int w = source.w < target.w ? source.w : target.w;
    int h = source.h < target.h ? source.h : target.h;
    int same = from->format->palette && to->format->palette;
    if (!same && to->format->palette) {
        return set_error("Idunn cannot copy to a surface with a palette yet");
    }
    const SDL_PixelFormat *format = to->format;
    int is_argb = format->format == FORMAT_ARGB8888;
    for (int y = 0; y < h; y++) {
        char *row = pixel(to, target.x, target.y + y);
        if (same) {
            memmove(row, pixel(from, source.x, source.y + y), (size_t)w);
            continue;
        }
        uint32_t *pixels = (uint32_t *)row;
        read_argb(from, source.x, source.y + y, w, pixels);
        for (int x = 0; !is_argb && x < w; x++) {
            uint32_t argb = pixels[x];
            uint32_t channels[4] = {argb >> 16 & 255, argb >> 8 & 255, argb & 255, argb >> 24};
            pixels[x] = 0;
            for (int i = 0; i < 4; i++) {
                pixels[x] |= channels[i] >> format->losses[i] << format->shifts[i] &
                             format->masks[i];
            }
        }
    }
    return 0;
}

EXPORT int SDL_UpperBlit(SDL_Surface *from, const SDL_Rect *from_area, SDL_Surface *to,
                         SDL_Rect *to_area) {
    if (!from || !to) return set_error("no surface");
    SDL_Rect source = from_area ? *from_area : (SDL_Rect){0, 0, from->w, from->h};
    int x = to_area ? to_area->x : 0, y = to_area ? to_area->y : 0;
    // What lies outside one surface is left out in the other one too.
    SDL_Rect inside = cut(&source, from->w, from->h);
    SDL_Rect wanted = {x + inside.x - source.x, y + inside.y - source.y, inside.w, inside.h};
    SDL_Rect target = cut(&wanted, to->w, to->h);
    inside.x += target.x - wanted.x;
    inside.y += target.y - wanted.y;
    inside.w = target.w;
    inside.h = target.h;
    if (to_area) *to_area = target;
    if (target.w == 0 || target.h == 0) return 0;
    return SDL_LowerBlit(from, &inside, to, &target);
}
