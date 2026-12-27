// Idunn's SDL2 for the guest. Windows, drawing, input and sound output
// come from the host's SDL2 through Host.c. Surfaces, sound callbacks, locks
// and errors of our own are handled here. This is our own implementation of
// the public SDL2 interface, not a copy of SDL2.
#pragma once

#include "../LibSystem/LibSystem.h"

enum {
#define BRIDGED(name, signature) NUMBER_##name,
#include "Bridge.def"
#undef BRIDGED
};

// Host.c
struct pair {
    unsigned long first, second;
};
struct pair host_call(long number, const long *arguments, char *text, size_t size);
#define HOST_WITH_TEXT(name, text, size, ...)                                                      \
    host_call(NUMBER_##name, (const long[6]){__VA_ARGS__}, text, size)
#define HOST(name, ...) HOST_WITH_TEXT(name, NULL, 0, __VA_ARGS__).first

// System.c
typedef union {
    uint32_t type;
    uint8_t bytes[56];
} SDL_Event;
int set_error(const char *text); // returns -1
EXPORT void SDL_Delay(uint32_t milliseconds);

// Audio.c
void pump_audio(void); // call it wherever the program waits or finishes a frame
void close_audio(void);

// Surface.c
typedef struct {
    int x, y, w, h;
} SDL_Rect;
typedef struct {
    uint8_t r, g, b, a;
} SDL_Color;
typedef struct {
    int ncolors;
    SDL_Color *colors;
    uint32_t version;
    int refcount;
} SDL_Palette;
typedef struct SDL_PixelFormat {
    uint32_t format;
    SDL_Palette *palette;
    uint8_t BitsPerPixel, BytesPerPixel;
    uint8_t padding[2];
    uint32_t masks[4]; // red, green, blue, alpha
    uint8_t losses[4];
    uint8_t shifts[4];
    int refcount;
    struct SDL_PixelFormat *next;
} SDL_PixelFormat;
typedef struct {
    uint32_t flags;
    SDL_PixelFormat *format;
    int w, h;
    int pitch;
    void *pixels;
    void *userdata;
    int locked;
    void *list_blitmap;
    SDL_Rect clip_rect;
    void *map;
    int refcount;
} SDL_Surface;
#define FORMAT_INDEX8 0x13000801
#define FORMAT_ARGB8888 0x16362004
// Convert pixels of `from` to ARGB8888.
void read_argb(const SDL_Surface *from, int x, int y, int count, uint32_t *to);
