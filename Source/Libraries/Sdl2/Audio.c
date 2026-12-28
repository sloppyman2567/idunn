// Sound. A thread for each device asks the program for sound, and queues it on
// the host.
#include "../LibSystem/Pthread.h"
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
enum { MAX_DEVICES = 4 };

static struct device {
    uint32_t id; // 0 if unused
    int paused, closing;
    SDL_AudioSpec spec;
    uint8_t *buffer;
    pthread_t thread;
    pthread_mutex_t lock; // held while the program makes sound
} devices[MAX_DEVICES];
static pthread_mutex_t devices_lock = PTHREAD_RECURSIVE_MUTEX_INITIALIZER;

static struct device *find_device(uint32_t id) {
    for (int i = 0; id && i < MAX_DEVICES; i++) {
        if (__atomic_load_n(&devices[i].id, __ATOMIC_ACQUIRE) == id) return &devices[i];
    }
    return NULL;
}

// Keep two buffers queued: one for the host to take next, and one for the time
// that the program needs to make another. The host takes a whole buffer at
// once, so look several times in the time that one plays.
static void *make_sound(void *argument) {
    struct device *device = argument;
    const SDL_AudioSpec *spec = &device->spec;
    uint32_t bytes_per_second = (uint32_t)spec->freq * spec->channels * (spec->format & 0xff) / 8;
    uint32_t milliseconds = (uint32_t)(spec->size * 1000ull / bytes_per_second);
    pthread_setname_np("SDL audio");
    while (!__atomic_load_n(&device->closing, __ATOMIC_ACQUIRE)) {
        if (__atomic_load_n(&device->paused, __ATOMIC_ACQUIRE) ||
            (uint32_t)HOST(SDL_GetQueuedAudioSize, device->id) > spec->size) {
            SDL_Delay(milliseconds / 4 + 1);
            continue;
        }
        memset(device->buffer, spec->silence, spec->size);
        pthread_mutex_lock(&device->lock);
        if (!device->paused) spec->callback(spec->userdata, device->buffer, (int)spec->size);
        pthread_mutex_unlock(&device->lock);
        // If the host lost its device, go on at the speed of one.
        if ((int)HOST(SDL_QueueAudio, device->id, (long)device->buffer, spec->size)) {
            SDL_Delay(milliseconds + 1);
        }
    }
    return NULL;
}

EXPORT uint32_t SDL_OpenAudioDevice(const char *name, int is_capture, const SDL_AudioSpec *desired,
                                    SDL_AudioSpec *obtained, int allowed_changes) {
    (void)allowed_changes; // the host converts, so nothing has to change
    if (is_capture) {
        set_error("Idunn does not support recording yet");
        return 0;
    }
    pthread_mutex_lock(&devices_lock);
    struct device *device = NULL;
    for (int i = MAX_DEVICES - 1; i >= 0; i--) {
        if (!devices[i].id) device = &devices[i];
    }
    uint32_t id = 0;
    if (!device) {
        set_error("too many sound devices");
        goto done;
    }
    SDL_AudioSpec wanted = *desired, result;
    wanted.callback = NULL;
    wanted.userdata = NULL;
    id = (uint32_t)HOST(SDL_OpenAudioDevice, (long)name, 0, (long)&wanted, (long)&result, 0);
    if (!id) goto done;
    result.callback = desired->callback;
    result.userdata = desired->userdata;
    *device = (struct device){
        .id = id,
        .paused = 1,
        .spec = result,
        .lock = PTHREAD_RECURSIVE_MUTEX_INITIALIZER,
    };
    // Without a callback the program queues sound itself.
    if (result.callback) {
        device->buffer = malloc(result.size);
        if (!device->buffer || pthread_create(&device->thread, NULL, make_sound, device)) {
            free(device->buffer);
            device->id = 0;
            HOST(SDL_CloseAudioDevice, id);
            set_error("out of memory");
            id = 0;
            goto done;
        }
    }
    if (obtained) *obtained = result;
done:
    pthread_mutex_unlock(&devices_lock);
    return id;
}

EXPORT void SDL_CloseAudioDevice(uint32_t id) {
    pthread_mutex_lock(&devices_lock);
    struct device *device = find_device(id);
    if (device) {
        if (device->thread) {
            __atomic_store_n(&device->closing, 1, __ATOMIC_RELEASE);
            pthread_join(device->thread, NULL);
        }
        HOST(SDL_CloseAudioDevice, id);
        free(device->buffer);
        __atomic_store_n(&device->id, 0, __ATOMIC_RELEASE);
    }
    pthread_mutex_unlock(&devices_lock);
}

void close_audio(void) {
    for (int i = 0; i < MAX_DEVICES; i++) SDL_CloseAudioDevice(devices[i].id);
}

EXPORT void SDL_LockAudioDevice(uint32_t id) {
    struct device *device = find_device(id);
    if (device) pthread_mutex_lock(&device->lock);
}
EXPORT void SDL_UnlockAudioDevice(uint32_t id) {
    struct device *device = find_device(id);
    if (device) pthread_mutex_unlock(&device->lock);
}

EXPORT void SDL_PauseAudioDevice(uint32_t id, int paused) {
    struct device *device = find_device(id);
    if (device) {
        // After this returns, a paused device does not call the program.
        pthread_mutex_lock(&device->lock);
        __atomic_store_n(&device->paused, paused != 0, __ATOMIC_RELEASE);
        pthread_mutex_unlock(&device->lock);
    }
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
EXPORT void SDL_LockAudio(void) { SDL_LockAudioDevice(default_device); }
EXPORT void SDL_UnlockAudio(void) { SDL_UnlockAudioDevice(default_device); }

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
