// Displays, windows, renderers and textures.
#include "Sdl2.h"

// A texture keeps a guest copy of its pixels for SDL_LockTexture.
typedef struct texture {
    struct texture *next;
    void *renderer;
    void *host;
    int w, h, pixel_size;
    SDL_Rect locked;
    char *pixels;
} SDL_Texture;

static SDL_Texture *textures;

EXPORT int SDL_GetNumVideoDisplays(void) { return (int)HOST(SDL_GetNumVideoDisplays); }
EXPORT int SDL_GetCurrentDisplayMode(int display, void *mode) {
    int result = (int)HOST(SDL_GetCurrentDisplayMode, display, (long)mode);
    // The last field is a pointer for the video driver.
    if (mode) memset((char *)mode + 16, 0, sizeof(void *));
    return result;
}
EXPORT int SDL_GetDisplayBounds(int display, SDL_Rect *bounds) {
    return (int)HOST(SDL_GetDisplayBounds, display, (long)bounds);
}

EXPORT void *SDL_CreateWindow(const char *title, int x, int y, int w, int h, uint32_t flags) {
    enum { WINDOW_METAL = 0x20000000 };
    return (void *)HOST(SDL_CreateWindow, (long)title, x, y, w, h, flags & ~WINDOW_METAL);
}
EXPORT void SDL_DestroyWindow(void *window) { HOST(SDL_DestroyWindow, (long)window); }
EXPORT int SDL_GetWindowDisplayIndex(void *window) {
    return (int)HOST(SDL_GetWindowDisplayIndex, (long)window);
}
EXPORT uint32_t SDL_GetWindowFlags(void *window) {
    return (uint32_t)HOST(SDL_GetWindowFlags, (long)window);
}
EXPORT uint32_t SDL_GetWindowID(void *window) {
    return (uint32_t)HOST(SDL_GetWindowID, (long)window);
}
EXPORT void SDL_GetWindowSize(void *window, int *w, int *h) {
    HOST(SDL_GetWindowSize, (long)window, (long)w, (long)h);
}
EXPORT int SDL_SetWindowFullscreen(void *window, uint32_t flags) {
    return (int)HOST(SDL_SetWindowFullscreen, (long)window, flags);
}
EXPORT void SDL_SetWindowMinimumSize(void *window, int w, int h) {
    HOST(SDL_SetWindowMinimumSize, (long)window, w, h);
}
EXPORT void SDL_SetWindowSize(void *window, int w, int h) {
    HOST(SDL_SetWindowSize, (long)window, w, h);
}
EXPORT void SDL_SetWindowTitle(void *window, const char *title) {
    HOST(SDL_SetWindowTitle, (long)window, (long)title);
}

EXPORT void SDL_SetWindowIcon(void *window, SDL_Surface *icon) {
    if (!icon || icon->w <= 0 || icon->h <= 0) return;
    int pitch = icon->w * 4;
    long size = (long)pitch * icon->h;
    uint32_t *pixels = malloc((size_t)size);
    if (!pixels) return;
    for (int y = 0; y < icon->h; y++) read_argb(icon, 0, y, icon->w, pixels + (long)y * icon->w);

    // The host's surface needs pixels that stay where they are.
    long copy = (long)HOST(SDL_malloc, size);
    if (copy) {
        HOST(SDL_memcpy, copy, (long)pixels, size);
        long surface = (long)HOST(SDL_CreateRGBSurfaceWithFormatFrom, copy, icon->w, icon->h, 32,
                                  pitch, FORMAT_ARGB8888);
        if (surface) {
            HOST(SDL_SetWindowIcon, (long)window, surface);
            HOST(SDL_FreeSurface, surface);
        }
        HOST(SDL_free, copy);
    }
    free(pixels);
}

// Drawing on a window without a renderer.
static const char no_window_surface[] = "Idunn does not support window surfaces yet";
EXPORT SDL_Surface *SDL_GetWindowSurface(void *window) {
    (void)window;
    set_error(no_window_surface);
    return NULL;
}
EXPORT int SDL_UpdateWindowSurface(void *window) {
    (void)window;
    return set_error(no_window_surface);
}
EXPORT int SDL_UpdateWindowSurfaceRects(void *window, const SDL_Rect *areas, int count) {
    (void)areas;
    (void)count;
    return SDL_UpdateWindowSurface(window);
}

EXPORT void *SDL_CreateRenderer(void *window, int driver, uint32_t flags) {
    return (void *)HOST(SDL_CreateRenderer, (long)window, driver, flags);
}

static void free_texture(SDL_Texture *texture) {
    for (SDL_Texture **link = &textures; *link; link = &(*link)->next) {
        if (*link != texture) continue;
        *link = texture->next;
        free(texture->pixels);
        free(texture);
        return;
    }
}

EXPORT void SDL_DestroyRenderer(void *renderer) {
    // The host destroys its textures.
    for (SDL_Texture *texture = textures, *next; texture; texture = next) {
        next = texture->next;
        if (texture->renderer == renderer) free_texture(texture);
    }
    HOST(SDL_DestroyRenderer, (long)renderer);
}

EXPORT int SDL_GetRendererInfo(void *renderer, void *info) {
    int result = (int)HOST(SDL_GetRendererInfo, (long)renderer, (long)info);
    // The first field, the name, points to the host's memory.
    if (info) *(const char **)info = "host";
    return result;
}
EXPORT int SDL_GetRendererOutputSize(void *renderer, int *w, int *h) {
    return (int)HOST(SDL_GetRendererOutputSize, (long)renderer, (long)w, (long)h);
}
EXPORT int SDL_RenderClear(void *renderer) { return (int)HOST(SDL_RenderClear, (long)renderer); }
EXPORT int SDL_RenderCopy(void *renderer, SDL_Texture *texture, const SDL_Rect *from,
                          const SDL_Rect *to) {
    if (!texture) return set_error("no texture");
    return (int)HOST(SDL_RenderCopy, (long)renderer, (long)texture->host, (long)from, (long)to);
}
EXPORT void SDL_RenderPresent(void *renderer) {
    pump_audio();
    HOST(SDL_RenderPresent, (long)renderer);
}
EXPORT int SDL_RenderSetIntegerScale(void *renderer, int enable) {
    return (int)HOST(SDL_RenderSetIntegerScale, (long)renderer, enable);
}
EXPORT int SDL_RenderSetLogicalSize(void *renderer, int w, int h) {
    return (int)HOST(SDL_RenderSetLogicalSize, (long)renderer, w, h);
}
EXPORT int SDL_SetRenderDrawColor(void *renderer, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    return (int)HOST(SDL_SetRenderDrawColor, (long)renderer, r, g, b, a);
}
EXPORT int SDL_SetRenderTarget(void *renderer, SDL_Texture *texture) {
    return (int)HOST(SDL_SetRenderTarget, (long)renderer, texture ? (long)texture->host : 0);
}

EXPORT SDL_Texture *SDL_CreateTexture(void *renderer, uint32_t format, int access, int w, int h) {
    int pixel_size = format & 0xff;
    // Formats with a fourth letter code store their planes separately.
    if (format >> 28 != 1 || pixel_size == 0) {
        set_error("Idunn does not support this texture format yet");
        return NULL;
    }
    SDL_Texture *texture = calloc(1, sizeof *texture);
    if (!texture) {
        set_error("out of memory");
        return NULL;
    }
    texture->host = (void *)HOST(SDL_CreateTexture, (long)renderer, format, access, w, h);
    if (!texture->host) {
        free(texture);
        return NULL;
    }
    texture->renderer = renderer;
    texture->w = w;
    texture->h = h;
    texture->pixel_size = pixel_size;
    texture->next = textures;
    textures = texture;
    return texture;
}

EXPORT void SDL_DestroyTexture(SDL_Texture *texture) {
    if (!texture) return;
    HOST(SDL_DestroyTexture, (long)texture->host);
    free_texture(texture);
}

EXPORT int SDL_UpdateTexture(SDL_Texture *texture, const SDL_Rect *area, const void *pixels,
                             int pitch) {
    if (!texture) return set_error("no texture");
    SDL_Rect all = {0, 0, texture->w, texture->h};
    if (!area) area = &all;
    if (area->w <= 0 || area->h <= 0) return 0;
    // The last row may end before the pitch does.
    long size = (long)pitch * (area->h - 1) + (long)area->w * texture->pixel_size;
    return (int)HOST(SDL_UpdateTexture, (long)texture->host, (long)area, (long)pixels, pitch,
                     size);
}

EXPORT int SDL_LockTexture(SDL_Texture *texture, const SDL_Rect *area, void **pixels, int *pitch) {
    if (!texture) return set_error("no texture");
    SDL_Rect all = {0, 0, texture->w, texture->h};
    texture->locked = area ? *area : all;
    if (texture->locked.x < 0 || texture->locked.y < 0 || texture->locked.w < 0 ||
        texture->locked.h < 0 || texture->locked.x > texture->w - texture->locked.w ||
        texture->locked.y > texture->h - texture->locked.h) {
        return set_error("the area is outside the texture");
    }
    int row = texture->w * texture->pixel_size;
    if (!texture->pixels) texture->pixels = calloc((size_t)texture->h, (size_t)row);
    if (!texture->pixels) return set_error("out of memory");
    *pixels = texture->pixels + (long)texture->locked.y * row +
              (long)texture->locked.x * texture->pixel_size;
    *pitch = row;
    return 0;
}

EXPORT void SDL_UnlockTexture(SDL_Texture *texture) {
    if (!texture || !texture->pixels) return;
    int row = texture->w * texture->pixel_size;
    SDL_UpdateTexture(texture, &texture->locked,
                      texture->pixels + (long)texture->locked.y * row +
                          (long)texture->locked.x * texture->pixel_size,
                      row);
}

EXPORT SDL_Texture *SDL_CreateTextureFromSurface(void *renderer, SDL_Surface *surface) {
    enum { ACCESS_STATIC = 0, BLENDMODE_BLEND = 1 };
    if (!surface) {
        set_error("no surface");
        return NULL;
    }
    uint32_t *pixels = malloc((size_t)surface->w * (size_t)surface->h * 4);
    if (!pixels) {
        set_error("out of memory");
        return NULL;
    }
    SDL_Texture *texture =
        SDL_CreateTexture(renderer, FORMAT_ARGB8888, ACCESS_STATIC, surface->w, surface->h);
    if (texture) {
        for (int y = 0; y < surface->h; y++) {
            read_argb(surface, 0, y, surface->w, pixels + (long)y * surface->w);
        }
        SDL_UpdateTexture(texture, NULL, pixels, surface->w * 4);
        if (surface->format->masks[3]) {
            HOST(SDL_SetTextureBlendMode, (long)texture->host, BLENDMODE_BLEND);
        }
    }
    free(pixels);
    return texture;
}
