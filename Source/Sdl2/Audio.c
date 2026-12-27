// Sound. SDL2 asks a program for sound on a thread of its own. The guest has
// one thread, so pump_audio asks whenever the program calls a function that
// it also calls while it waits, and queues enough for the time in between.
#include "Sdl2.h"

typedef void audio_callback(void *userdata, uint8_t *stream, int size);

typedef struct {
    int freq;
    uint16_t format;
    uint8_t channels;
    uint8_t silence;
    uint16_t samples;
    uint16_t padding;
    uint32_t size;
    audio_callback *callback;
    void *userdata;
} SDL_AudioSpec;

enum { AUDIO_U8 = 0x8, AUDIO_S8 = 0x8008, AUDIO_S16 = 0x8010 };
enum { QUEUED_MILLISECONDS = 70, MAX_DEVICES = 4 };

static struct device {
    uint32_t id; // 0 if unused
    int paused;
    SDL_AudioSpec spec;
    uint8_t *buffer;
} devices[MAX_DEVICES];

static struct device *find_device(uint32_t id) {
    for (int i = 0; id && i < MAX_DEVICES; i++) {
        if (devices[i].id == id) return &devices[i];
    }
    return NULL;
}

void pump_audio(void) {
    static int busy; // a callback may wait or draw
    if (busy) return;
    busy = 1;
    for (int i = 0; i < MAX_DEVICES; i++) {
        struct device *device = &devices[i];
        if (!device->id || device->paused || !device->spec.callback) continue;
        const SDL_AudioSpec *spec = &device->spec;
        uint32_t frame = spec->channels * (spec->format & 0xffu) / 8;
        uint32_t wanted = (uint32_t)spec->freq * QUEUED_MILLISECONDS / 1000 * frame;
        if (wanted < 2 * spec->size) wanted = 2 * spec->size;
        uint32_t queued = (uint32_t)HOST(SDL_GetQueuedAudioSize, device->id);
        while (queued < wanted && !device->paused) {
            memset(device->buffer, spec->silence, spec->size);
            spec->callback(spec->userdata, device->buffer, (int)spec->size);
            if (!device->id) break; // the callback closed it
            if ((int)HOST(SDL_QueueAudio, device->id, (long)device->buffer, spec->size)) break;
            queued += spec->size;
        }
    }
    busy = 0;
}

EXPORT uint32_t SDL_OpenAudioDevice(const char *name, int is_capture, const SDL_AudioSpec *desired,
                                    SDL_AudioSpec *obtained, int allowed_changes) {
    (void)allowed_changes; // the host converts, so nothing has to change
    struct device *device = NULL;
    for (int i = MAX_DEVICES - 1; i >= 0; i--) {
        if (!devices[i].id) device = &devices[i];
    }
    if (!device || is_capture) {
        set_error(device ? "Idunn does not support recording yet" : "too many sound devices");
        return 0;
    }
    SDL_AudioSpec wanted = *desired, result;
    wanted.callback = NULL;
    wanted.userdata = NULL;
    uint32_t id =
        (uint32_t)HOST(SDL_OpenAudioDevice, (long)name, 0, (long)&wanted, (long)&result, 0);
    if (!id) return 0;
    result.callback = desired->callback;
    result.userdata = desired->userdata;
    if (!result.size || !(device->buffer = malloc(result.size))) {
        HOST(SDL_CloseAudioDevice, id);
        set_error("out of memory");
        return 0;
    }
    device->id = id;
    device->paused = 1;
    device->spec = result;
    if (obtained) *obtained = result;
    return id;
}

EXPORT void SDL_CloseAudioDevice(uint32_t id) {
    struct device *device = find_device(id);
    if (!device) return;
    device->id = 0;
    free(device->buffer);
    HOST(SDL_CloseAudioDevice, id);
}

void close_audio(void) {
    for (int i = 0; i < MAX_DEVICES; i++) SDL_CloseAudioDevice(devices[i].id);
}

EXPORT void SDL_PauseAudioDevice(uint32_t id, int paused) {
    struct device *device = find_device(id);
    if (device) device->paused = paused != 0;
    HOST(SDL_PauseAudioDevice, id, paused);
}

EXPORT int SDL_QueueAudio(uint32_t id, const void *data, uint32_t size) {
    return (int)HOST(SDL_QueueAudio, id, (long)data, size);
}
EXPORT uint32_t SDL_GetQueuedAudioSize(uint32_t id) {
    return (uint32_t)HOST(SDL_GetQueuedAudioSize, id);
}
EXPORT void SDL_ClearQueuedAudio(uint32_t id) { HOST(SDL_ClearQueuedAudio, id); }

// The device of the older functions without a device number.
static uint32_t default_device;

EXPORT int SDL_OpenAudio(SDL_AudioSpec *desired, SDL_AudioSpec *obtained) {
    if (default_device) return set_error("sound is already open");
    default_device = SDL_OpenAudioDevice(NULL, 0, desired, obtained, 0);
    return default_device ? 0 : -1;
}
EXPORT void SDL_CloseAudio(void) {
    SDL_CloseAudioDevice(default_device);
    default_device = 0;
}
EXPORT void SDL_PauseAudio(int paused) {
    if (default_device) SDL_PauseAudioDevice(default_device, paused);
}

EXPORT void SDL_MixAudioFormat(uint8_t *to, const uint8_t *from, uint16_t format, uint32_t size,
                               int volume) {
    if (format != AUDIO_S16) return;
    int16_t *target = (int16_t *)to;
    const int16_t *source = (const int16_t *)from;
    for (uint32_t i = 0; i < size / 2; i++) {
        int sum = target[i] + source[i] * volume / 128;
        target[i] = (int16_t)(sum > 32767 ? 32767 : sum < -32768 ? -32768 : sum);
    }
}

// Conversion to 16-bit sound. Programs see the first fields. The rest is ours
// and says how to convert.
typedef struct __attribute__((packed)) {
    int needed;
    uint16_t src_format, dst_format;
    double rate_incr;
    uint8_t *buf;
    int len, len_cvt, len_mult;
    double len_ratio;
    int src_channels, dst_channels, src_rate, dst_rate;
    void *unused[8];
    int filter_index;
} SDL_AudioCVT;

EXPORT int SDL_BuildAudioCVT(SDL_AudioCVT *cvt, uint16_t src_format, uint8_t src_channels,
                             int src_rate, uint16_t dst_format, uint8_t dst_channels,
                             int dst_rate) {
    if ((src_format != AUDIO_U8 && src_format != AUDIO_S8 && src_format != AUDIO_S16) ||
        dst_format != AUDIO_S16 || src_channels < 1 || src_channels > 2 || dst_channels < 1 ||
        dst_channels > 2 || src_rate <= 0 || dst_rate <= 0) {
        return set_error("Idunn cannot convert this sound format yet");
    }
    memset(cvt, 0, sizeof *cvt);
    cvt->needed = src_format != dst_format || src_channels != dst_channels || src_rate != dst_rate;
    cvt->src_format = src_format;
    cvt->dst_format = dst_format;
    cvt->src_channels = src_channels;
    cvt->dst_channels = dst_channels;
    cvt->src_rate = src_rate;
    cvt->dst_rate = dst_rate;
    cvt->rate_incr = (double)dst_rate / src_rate;
    cvt->len_ratio = cvt->rate_incr * (2.0 * dst_channels) /
                     ((src_format == AUDIO_S16 ? 2.0 : 1.0) * src_channels);
    cvt->len_mult = (int)cvt->len_ratio + 1;
    return cvt->needed;
}

EXPORT int SDL_ConvertAudio(SDL_AudioCVT *cvt) {
    if (!cvt->buf) return set_error("no buffer");
    if (!cvt->needed) {
        cvt->len_cvt = cvt->len;
        return 0;
    }
    int sample_size = cvt->src_format == AUDIO_S16 ? 2 : 1;
    long frames = cvt->len / (sample_size * cvt->src_channels);
    int16_t *source = malloc((size_t)(frames + 1) * 2 * sizeof *source);
    if (!source) return set_error("out of memory");
    for (long i = 0; i < frames; i++) {
        for (int side = 0; side < 2; side++) {
            long at = i * cvt->src_channels + (cvt->src_channels == 2 ? side : 0);
            int16_t whole;
            int value = cvt->buf[at * sample_size];
            if (cvt->src_format == AUDIO_U8) value = (value - 128) * 256;
            if (cvt->src_format == AUDIO_S8) value = (int8_t)value * 256;
            if (cvt->src_format == AUDIO_S16) {
                memcpy(&whole, cvt->buf + at * 2, sizeof whole);
                value = whole;
            }
            source[i * 2 + side] = (int16_t)value;
        }
    }
    long result = frames * cvt->dst_rate / cvt->src_rate;
    int16_t *target = (int16_t *)cvt->buf;
    for (long i = 0; i < result; i++) {
        // On a straight line between the two nearest samples.
        long position = i * cvt->src_rate, at = position / cvt->dst_rate;
        long part = position % cvt->dst_rate, next = at + 1 < frames ? at + 1 : at;
        int sides[2];
        for (int side = 0; side < 2; side++) {
            long from = source[at * 2 + side], to = source[next * 2 + side];
            sides[side] = (int)(from + (to - from) * part / cvt->dst_rate);
        }
        if (cvt->dst_channels == 2) {
            target[i * 2] = (int16_t)sides[0];
            target[i * 2 + 1] = (int16_t)sides[1];
        } else {
            target[i] = (int16_t)((sides[0] + sides[1]) / 2);
        }
    }
    free(source);
    cvt->len_cvt = (int)(result * cvt->dst_channels * 2);
    return 0;
}
