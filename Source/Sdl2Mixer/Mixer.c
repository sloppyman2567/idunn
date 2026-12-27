// Idunn's SDL2_mixer for the guest: sound effects, and music that the
// program makes itself. Music files are not supported. This is our own
// implementation of the public interface, not a copy of SDL2_mixer.
#include "../LibSystem/LibSystem.h"

typedef struct {
    int freq;
    uint16_t format;
    uint8_t channels, silence;
    uint16_t samples, padding;
    uint32_t size;
    void (*callback)(void *userdata, uint8_t *stream, int size);
    void *userdata;
} SDL_AudioSpec;
uint32_t SDL_OpenAudioDevice(const char *name, int is_capture, const SDL_AudioSpec *desired,
                             SDL_AudioSpec *obtained, int allowed_changes);
void SDL_CloseAudioDevice(uint32_t device);
void SDL_PauseAudioDevice(uint32_t device, int paused);
void SDL_LockAudioDevice(uint32_t device);
void SDL_UnlockAudioDevice(uint32_t device);

enum { AUDIO_S16 = 0x8010, CHANNEL_POST = -2, DEFAULT_CHANNELS = 8, MAX_VOLUME = 128 };

typedef struct {
    int allocated;
    uint8_t *abuf;
    uint32_t alen;
    uint8_t volume;
} Mix_Chunk;
typedef void effect(int channel, void *stream, int size, void *userdata);
typedef void effect_done(int channel, void *userdata);
typedef void music(void *userdata, uint8_t *stream, int size);

struct channel {
    const Mix_Chunk *chunk; // NULL if silent
    uint32_t position;
    int loops; // left after this one, -1 forever
    uint8_t sides[2];
};

static uint32_t device;
static SDL_AudioSpec spec;
static struct channel *channels;
static int channel_count;
static music *hooked_music;
static void *music_data;
static struct {
    effect *run;
    effect_done *done;
    void *userdata;
} post;

// The sound thread runs `mix` under the device's lock.
static void unlock_at_return(uint32_t *held) { SDL_UnlockAudioDevice(*held); }
#define LOCK                                                                                       \
    __attribute__((cleanup(unlock_at_return))) uint32_t held = device;                             \
    SDL_LockAudioDevice(held)

static void mix_channel(struct channel *channel, int16_t *stream, int samples) {
    for (int i = 0; i < samples && channel->chunk; i++) {
        const Mix_Chunk *chunk = channel->chunk;
        int16_t sample;
        memcpy(&sample, chunk->abuf + channel->position, sizeof sample);
        int volume = chunk->volume > MAX_VOLUME ? MAX_VOLUME : chunk->volume;
        int sum = stream[i] + sample * volume / MAX_VOLUME * channel->sides[i & 1] / 255;
        stream[i] = (int16_t)(sum > 32767 ? 32767 : sum < -32768 ? -32768 : sum);
        channel->position += 2;
        if (channel->position + 2 <= chunk->alen) continue;
        channel->position = 0;
        if (channel->loops == 0) {
            channel->chunk = NULL;
        } else if (channel->loops > 0) {
            channel->loops--;
        }
    }
}

static void mix(void *userdata, uint8_t *stream, int size) {
    (void)userdata;
    if (hooked_music) hooked_music(music_data, stream, size);
    for (int i = 0; i < channel_count; i++) mix_channel(&channels[i], (int16_t *)stream, size / 2);
    if (post.run) post.run(CHANNEL_POST, stream, size, post.userdata);
}

EXPORT int Mix_AllocateChannels(int count) {
    LOCK;
    if (count < 0) return channel_count;
    struct channel *larger = realloc(channels, (size_t)(count + 1) * sizeof *channels);
    if (!larger) return channel_count;
    channels = larger;
    for (int i = channel_count; i < count; i++) {
        channels[i] = (struct channel){.sides = {255, 255}};
    }
    return channel_count = count;
}

EXPORT int Mix_OpenAudioDevice(int frequency, uint16_t format, int sides, int size,
                               const char *name, int allowed_changes) {
    // Always 16-bit stereo. Programs ask Mix_QuerySpec what they got.
    (void)format;
    (void)sides;
    if (device) return 0;
    SDL_AudioSpec wanted = {
        .freq = frequency, .format = AUDIO_S16, .channels = 2, .samples = (uint16_t)size,
        .callback = mix};
    device = SDL_OpenAudioDevice(name, 0, &wanted, &spec, allowed_changes);
    if (!device) return -1;
    if (!channel_count) Mix_AllocateChannels(DEFAULT_CHANNELS);
    SDL_PauseAudioDevice(device, 0);
    return 0;
}

EXPORT int Mix_OpenAudio(int frequency, uint16_t format, int sides, int size) {
    return Mix_OpenAudioDevice(frequency, format, sides, size, NULL, 0);
}

EXPORT void Mix_CloseAudio(void) {
    if (!device) return;
    SDL_CloseAudioDevice(device);
    device = 0;
    hooked_music = NULL;
    if (post.done) post.done(CHANNEL_POST, post.userdata);
    post.run = NULL;
    post.done = NULL;
    Mix_AllocateChannels(0);
}

EXPORT int Mix_QuerySpec(int *frequency, uint16_t *format, int *sides) {
    if (device && frequency) *frequency = spec.freq;
    if (device && format) *format = spec.format;
    if (device && sides) *sides = spec.channels;
    return device != 0;
}

EXPORT int Mix_PlayChannel(int number, Mix_Chunk *chunk, int loops) {
    LOCK;
    if (!chunk || chunk->alen < 2 || number >= channel_count) return -1;
    for (int i = 0; number < 0 && i < channel_count; i++) {
        if (!channels[i].chunk) number = i;
    }
    if (number < 0) return -1;
    channels[number] = (struct channel){chunk, 0, loops, {255, 255}};
    return number;
}

EXPORT int Mix_HaltChannel(int number) {
    LOCK;
    for (int i = 0; i < channel_count; i++) {
        if (number == -1 || number == i) channels[i].chunk = NULL;
    }
    return 0;
}

EXPORT int Mix_Playing(int number) {
    LOCK;
    int count = 0;
    for (int i = 0; i < channel_count; i++) {
        if (number == -1 || number == i) count += channels[i].chunk != NULL;
    }
    return count;
}

EXPORT int Mix_SetPanning(int number, uint8_t left, uint8_t right) {
    LOCK;
    if (number < 0 || number >= channel_count) return 0;
    channels[number].sides[0] = left;
    channels[number].sides[1] = right;
    return 1;
}

// Only effects on the finished sound.
EXPORT int Mix_RegisterEffect(int number, effect *run, effect_done *done, void *userdata) {
    LOCK;
    if (number != CHANNEL_POST || !run || post.run) return 0;
    post.run = run;
    post.done = done;
    post.userdata = userdata;
    return 1;
}

EXPORT void Mix_HookMusic(music *function, void *userdata) {
    LOCK;
    hooked_music = function;
    music_data = userdata;
}

// Music files.

EXPORT int Mix_Init(int flags) {
    (void)flags;
    return 0; // no file format is available
}
EXPORT void *Mix_LoadMUS(const char *path) {
    (void)path;
    return NULL;
}
EXPORT void Mix_FreeMusic(void *file) { (void)file; }
EXPORT int Mix_PlayMusic(void *file, int loops) {
    (void)file;
    (void)loops;
    return -1;
}
EXPORT int Mix_PlayingMusic(void) { return 0; }
EXPORT int Mix_HaltMusic(void) { return 0; }
EXPORT void Mix_PauseMusic(void) {}
EXPORT void Mix_ResumeMusic(void) {}
EXPORT int Mix_VolumeMusic(int volume) {
    (void)volume;
    return MAX_VOLUME;
}
EXPORT int Mix_SetMusicCMD(const char *command) { return command ? -1 : 0; }
