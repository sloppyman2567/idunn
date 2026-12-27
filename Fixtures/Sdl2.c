// Uses our SDL2 and SDL2_mixer with the host's dummy drivers, so no window
// opens and no sound plays. Returns 42, or the number of the check that failed.
typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned int u32;
typedef struct { u8 data[16]; } Guid;
typedef struct { int x, y, w, h; } Rect;
typedef struct { u8 r, g, b, a; } Color;
typedef struct { int ncolors; Color *colors; } Palette;
typedef struct { u32 format; Palette *palette; } Format;
typedef struct { u32 flags; Format *format; int w, h, pitch; void *pixels; } Surface;
typedef union { struct { u32 type, time, window; u8 state, repeat, pad[2]; int scancode, sym; } key; char bytes[56]; } Event;
typedef struct { int allocated; u8 *data; u32 size; u8 volume; } Chunk;
typedef struct __attribute__((packed)) {
    int needed; u16 from, to; double rate; u8 *buf; int len, len_cvt, len_mult; double len_ratio;
    void *filters[10]; int filter_index;
} Conversion;

int SDL_Init(u32), SDL_PollEvent(Event *), SDL_PeepEvents(Event *, int, int, u32, u32);
void SDL_Quit(void), SDL_Delay(u32);
u32 SDL_GetTicks(void);
const char *SDL_GetError(void), *SDL_GetKeyName(int);
Guid SDL_JoystickGetGUIDFromString(const char *);
void SDL_JoystickGetGUIDString(Guid, char *, int);
void *SDL_CreateWindow(const char *, int, int, int, int, u32), *SDL_CreateRenderer(void *, int, u32);
void SDL_GetWindowSize(void *, int *, int *), SDL_DestroyRenderer(void *), SDL_DestroyWindow(void *);
void *SDL_CreateTexture(void *, u32, int, int, int);
int SDL_LockTexture(void *, const Rect *, void **, int *), SDL_RenderCopy(void *, void *, const Rect *, const Rect *);
void SDL_UnlockTexture(void *), SDL_RenderPresent(void *);
void SDL_SetWindowIcon(void *, Surface *);
void *SDL_CreateTextureFromSurface(void *, Surface *);
Surface *SDL_CreateRGBSurface(u32, int, int, int, u32, u32, u32, u32);
Surface *SDL_CreateRGBSurfaceWithFormatFrom(void *, int, int, int, int, u32);
int SDL_SetPaletteColors(Palette *, const Color *, int, int), SDL_FillRect(Surface *, const Rect *, u32);
int SDL_LowerBlit(Surface *, Rect *, Surface *, Rect *), SDL_UpperBlit(Surface *, const Rect *, Surface *, Rect *);
void SDL_FreeSurface(Surface *);
int SDL_BuildAudioCVT(Conversion *, u16, u8, int, u16, u8, int), SDL_ConvertAudio(Conversion *);
int Mix_OpenAudioDevice(int, u16, int, int, const char *, int), Mix_AllocateChannels(int);
int Mix_PlayChannel(int, Chunk *, int), Mix_Playing(int), Mix_SetPanning(int, u8, u8);
int Mix_RegisterEffect(int, void (*)(int, void *, int, void *), void *, void *);
void Mix_CloseAudio(void);
void SDL_LockAudioDevice(u32), SDL_UnlockAudioDevice(u32);
void *SDL_CreateThread(int (*)(void *), const char *, void *), *SDL_CreateSemaphore(u32);
void SDL_WaitThread(void *, int *);
unsigned long SDL_ThreadID(void);
int SDL_SemWait(void *), SDL_SemWaitTimeout(void *, u32), SDL_SemPost(void *), SDL_AtomicAdd(int *, int);
int strcmp(const char *, const char *);
void *malloc(unsigned long);

#define ARGB8888 0x16362004

static int check_pictures(void) {
    void *window = SDL_CreateWindow("Test", 0, 0, 320, 200, 0);
    int w = 0, h = 0;
    if (!window) return 10;
    SDL_GetWindowSize(window, &w, &h);
    if (w != 320 || h != 200) return 11;
    void *renderer = SDL_CreateRenderer(window, -1, 1 /* software */);
    void *texture = renderer ? SDL_CreateTexture(renderer, ARGB8888, 1, 4, 3) : 0;
    if (!texture) return 12;

    // A picture with a palette, copied into the locked part of a texture.
    Surface *picture = SDL_CreateRGBSurface(0, 4, 3, 8, 0, 0, 0, 0);
    Color colors[2] = {{1, 2, 3, 255}, {0x40, 0x50, 0x60, 255}};
    Rect corner = {2, 1, 9, 9}, part = {1, 1, 3, 2};
    if (SDL_SetPaletteColors(picture->format->palette, colors, 7, 2)) return 13;
    if (SDL_FillRect(picture, 0, 7) || SDL_FillRect(picture, &corner, 8)) return 14;
    void *pixels = 0;
    int pitch = 0;
    if (SDL_LockTexture(texture, &part, &pixels, &pitch) || pitch != 16) return 15;
    Surface *target = SDL_CreateRGBSurfaceWithFormatFrom(pixels, 3, 2, 32, pitch, ARGB8888);
    Rect from = part;
    if (!target || SDL_LowerBlit(picture, &from, target, 0)) return 16;
    u32 *row = pixels;
    if (row[0] != 0xff010203 || row[1] != 0xff405060 || row[2] != 0xff405060) return 17;
    // Partly outside the target.
    Rect to = {-1, 1, 0, 0};
    if (SDL_UpperBlit(picture, 0, target, &to) || to.x != 0 || to.y != 1 || to.w != 3 || to.h != 1) return 18;
    if (row[4] != 0xff010203) return 19;
    SDL_UnlockTexture(texture);
    SDL_FreeSurface(target);
    if (SDL_RenderCopy(renderer, texture, 0, &part)) return 20;
    texture = SDL_CreateTextureFromSurface(renderer, picture);
    if (!texture || SDL_RenderCopy(renderer, texture, 0, 0)) return 21;
    SDL_RenderPresent(renderer);
    SDL_SetWindowIcon(window, picture);
    SDL_FreeSurface(picture);
    SDL_DestroyRenderer(renderer);
    SDL_DestroyWindow(window);
    return 0;
}

static int check_input(void) {
    // Structures go to the host and back.
    Event event = {.key = {.type = 0x300, .scancode = 4, .sym = 'a'}}, received;
    while (SDL_PollEvent(&received)) {}
    if (SDL_PeepEvents(&event, 1, 0, 0, 0) != 1) return 30;
    do {
        if (!SDL_PollEvent(&received)) return 31;
    } while (received.key.type != 0x300);
    if (received.key.scancode != 4 || received.key.sym != 'a') return 32;
    // Strings from the host, and a structure in two registers.
    if (strcmp(SDL_GetKeyName('a'), "A")) return 33;
    const char *digits = "0300000012345678000000009abcdef0";
    char text[33];
    SDL_JoystickGetGUIDString(SDL_JoystickGetGUIDFromString(digits), text, sizeof text);
    if (strcmp(text, digits)) return 34;
    // Our own errors, and the host's.
    if (SDL_CreateRGBSurface(0, 1, 1, 5, 0, 0, 0, 0) || !*SDL_GetError()) return 35;
    void *none = SDL_CreateRenderer(0, -1, 0);
    if (none || !*SDL_GetError()) return 36;
    return 0;
}

static void *there, *back;
static int counter;
static unsigned long main_thread;
static int work(void *argument) {
    // Errors belong to the thread that made them.
    if (*SDL_GetError() || SDL_ThreadID() == main_thread) return 1;
    for (int i = 0; i < 100; i++) {
        SDL_SemWait(there);
        SDL_AtomicAdd(&counter, 1);
        SDL_SemPost(back);
    }
    return *(int *)argument;
}

static int check_threads(void) {
    int argument = 7, result = 0;
    main_thread = SDL_ThreadID();
    there = SDL_CreateSemaphore(0);
    back = SDL_CreateSemaphore(0);
    if (SDL_CreateRGBSurface(0, 1, 1, 5, 0, 0, 0, 0) || !*SDL_GetError()) return 40;
    void *thread = SDL_CreateThread(work, "worker", &argument);
    if (!thread || SDL_SemWaitTimeout(back, 5) != 1) return 41;
    for (int i = 1; i <= 100; i++) {
        SDL_SemPost(there);
        SDL_SemWait(back);
        if (counter != i) return 42 + 1;
    }
    SDL_WaitThread(thread, &result);
    return result == 7 ? 0 : 44;
}

static unsigned long sound_thread;
static int calls, loudest_left, loudest_right;
static void listen(int channel, void *stream, int size, void *userdata) {
    calls += channel == -2 && userdata == &calls;
    sound_thread = SDL_ThreadID();
    short *samples = stream;
    for (int i = 0; i < size / 4; i++) {
        if (samples[i * 2] > loudest_left) loudest_left = samples[i * 2];
        if (samples[i * 2 + 1] > loudest_right) loudest_right = samples[i * 2 + 1];
    }
}

static int check_sound(void) {
    // Two samples of 8-bit mono to four times the rate in 16-bit stereo.
    Conversion conversion;
    if (SDL_BuildAudioCVT(&conversion, 8, 1, 11025, 0x8010, 2, 44100) != 1) return 50;
    if (conversion.len_ratio != 16 || conversion.len_mult < 16) return 51;
    conversion.len = 2;
    conversion.buf = malloc(2 * conversion.len_mult);
    conversion.buf[0] = 128;
    conversion.buf[1] = 192;
    short *samples = (short *)conversion.buf;
    if (SDL_ConvertAudio(&conversion) || conversion.len_cvt != 32) return 52;
    if (samples[0] != 0 || samples[2] != 4096 || samples[7] != 12288 || samples[8] != 16384 || samples[15] != 16384) return 53;

    if (Mix_OpenAudioDevice(44100, 0x8010, 2, 1024, 0, 0) || Mix_AllocateChannels(2) != 2) return 54;
    if (!Mix_RegisterEffect(-2, listen, 0, &calls)) return 55;
    static short loud[2000];
    for (int i = 0; i < 2000; i++) loud[i] = 10000;
    Chunk chunk = {0, (u8 *)loud, sizeof loud, 64};
    // The sound thread must not run between these calls. SDL2_mixer does not
    // tell which device it opened, and a wrong number does nothing.
    for (u32 id = 1; id <= 16; id++) SDL_LockAudioDevice(id);
    int is_playing = Mix_PlayChannel(1, &chunk, 1) == 1 && Mix_SetPanning(1, 255, 51) && Mix_Playing(1) == 1;
    for (u32 id = 1; id <= 16; id++) SDL_UnlockAudioDevice(id);
    if (!is_playing) return 56;
    // Waiting plays the sound twice and ends it.
    u32 start = SDL_GetTicks();
    while (Mix_Playing(-1)) {
        if (SDL_GetTicks() - start > 5000) return 57;
        SDL_Delay(1);
    }
    if (!calls || loudest_left != 5000 || loudest_right != 1000) return 58;
    if (sound_thread == main_thread) return 59;
    Mix_CloseAudio();
    return 0;
}

int main(void) {
    if (SDL_Init(0x30)) return 1;
    int failed = check_pictures();
    if (!failed) failed = check_input();
    if (!failed) failed = check_threads();
    if (!failed) failed = check_sound();
    SDL_Quit();
    return failed ? failed : 42;
}
