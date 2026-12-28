// Sound goes to the host's SDL2, over the bridge that the guest's SDL2 uses too.
// Source/HostSdl.rs answers it.
#include "../../Libraries/Sdl2/Host.c"
#include "Host.h"

typedef struct {
    int rate;
    uint16_t format;
    uint8_t channels, silence;
    uint16_t samples, padding;
    uint32_t size;
    void *callback, *userdata;
} SDL_AudioSpec;
enum { SDL_INIT_AUDIO = 0x10 };

const char *getprogname(void);

uint32_t audio_open(int rate, uint16_t format, uint8_t channels, uint16_t frames) {
    // The desktop shows it with the volume, which it keeps for each name.
    HOST(SDL_SetHint, (long)"SDL_APP_NAME", (long)getprogname());
    if ((int)HOST(SDL_InitSubSystem, SDL_INIT_AUDIO)) return 0;
    SDL_AudioSpec wanted = {.rate = rate, .format = format, .channels = channels, .samples = frames}, result;
    // It converts whatever its own device does not have.
    return (uint32_t)HOST(SDL_OpenAudioDevice, 0, 0, (long)&wanted, (long)&result, 0);
}
void audio_close(uint32_t device) { HOST(SDL_CloseAudioDevice, device); }
void audio_pause(uint32_t device, _Bool pauses) { HOST(SDL_PauseAudioDevice, device, pauses); }
void audio_write(uint32_t device, const void *bytes, uint32_t size) {
    HOST(SDL_QueueAudio, device, (long)bytes, size);
}
uint32_t audio_waiting(uint32_t device) { return (uint32_t)HOST(SDL_GetQueuedAudioSize, device); }
void audio_clear(uint32_t device) { HOST(SDL_ClearQueuedAudio, device); }
