// Audio units: only the one that plays sound, RemoteIO. A thread asks the program
// for sound whenever the host has too little of it. There is no recording.
#include "AudioToolbox.h"
#include "../../Libraries/LibSystem/Pthread.h"

uint64_t mach_absolute_time(void);

enum { OUTPUT = 0, INPUT = 1 }; // the elements ("buses"): the speaker and the microphone
enum { MAXIMUM_CHANNELS = 8 };

struct AudioComponent {
    AudioComponentDescription description;
};
static struct AudioComponent remote_io = {
    {kAudioUnitType_Output, kAudioUnitSubType_RemoteIO, kAudioUnitManufacturer_Apple, 0, 0},
};

struct AudioUnit {
    pthread_mutex_t lock; // for everything below, but never held while the program is called
    pthread_cond_t changed;
    BOOL is_initialized, is_running, is_calling, is_disposed, has_thread;
    AudioStreamBasicDescription format;
    AURenderCallbackStruct callback;
    uint32_t maximum_frames, plays;
    uint32_t device, frames; // of the host, and how many each call is about
    unsigned char *samples;  // what the program fills, for each channel or for all
    unsigned char *mixed;    // the same with the channels side by side
    double time;             // in frames
    pthread_t thread;
};

static BOOL is_apart(const AudioStreamBasicDescription *format) {
    return format->mFormatFlags & kAudioFormatFlagIsNonInterleaved && format->mChannelsPerFrame > 1;
}
// Bytes of one frame with all of its channels.
static uint32_t frame_size(const AudioStreamBasicDescription *format) {
    return format->mBytesPerFrame * (is_apart(format) ? format->mChannelsPerFrame : 1);
}

// ---- The thread, with the lock except where it calls the program ----

static void wait_for_frames(AudioUnit unit, double frames) {
    double seconds = frames / unit->format.mSampleRate;
    struct timespec time = {(long)seconds, (long)((seconds - (double)(long)seconds) * 1e9)};
    pthread_cond_timedwait_relative_np(&unit->changed, &unit->lock, &time);
}

// Fills `mixed`. The program may be slower than the sound, or stop the unit.
static void ask_program(AudioUnit unit) {
    struct {
        uint32_t count;
        AudioBuffer buffers[MAXIMUM_CHANNELS];
    } list;
    BOOL apart = is_apart(&unit->format);
    uint32_t channels = unit->format.mChannelsPerFrame, frames = unit->frames, width = unit->format.mBytesPerFrame;
    uint32_t size = frames * width, all = frames * frame_size(&unit->format);
    AURenderCallbackStruct callback = unit->callback;
    AudioTimeStamp time = {.mSampleTime = unit->time, .mHostTime = mach_absolute_time(), .mRateScalar = 1};
    time.mFlags = kAudioTimeStampSampleTimeValid | kAudioTimeStampHostTimeValid;
    list.count = apart ? channels : 1;
    for (uint32_t i = 0; i < list.count; i++) {
        list.buffers[i] = (AudioBuffer){apart ? 1 : channels, size, unit->samples + i * size};
    }
    memset(unit->samples, 0, all);
    uint32_t flags = 0;
    OSStatus status = kAudioUnitErr_NoConnection;
    if (callback.inputProc) {
        unit->is_calling = YES;
        pthread_mutex_unlock(&unit->lock);
        @autoreleasepool {
            status = callback.inputProc(callback.inputProcRefCon, &flags, &time, OUTPUT, frames, (AudioBufferList *)&list);
        }
        pthread_mutex_lock(&unit->lock);
        unit->is_calling = NO;
        pthread_cond_broadcast(&unit->changed);
    }
    memset(unit->mixed, 0, all);
    if (status || flags & kAudioUnitRenderAction_OutputIsSilence) return;
    for (uint32_t i = 0; i < list.count; i++) {
        // The program may give buffers of its own, or less sound.
        const unsigned char *from = list.buffers[i].mData;
        uint32_t given = list.buffers[i].mDataByteSize < size ? list.buffers[i].mDataByteSize : size;
        if (!from) continue;
        if (!apart) {
            memcpy(unit->mixed, from, given);
            continue;
        }
        for (uint32_t frame = 0; frame < given / width; frame++) {
            memcpy(unit->mixed + (frame * channels + i) * width, from + frame * width, width);
        }
    }
}

// When to ask is taken from the callbacks of bifrost-emu (AAudio.cpp, 0BSD): about
// three calls wait in the host's queue. That follows the device and not a clock, so
// it cannot drift.
enum { CALLS_AHEAD = 3 };
static void *run(void *argument) {
    AudioUnit unit = argument;
    pthread_setname_np("audio unit");
    pthread_mutex_lock(&unit->lock);
    while (!unit->is_disposed) {
        if (!unit->is_running) {
            pthread_cond_wait(&unit->changed, &unit->lock);
            continue;
        }
        uint32_t size = frame_size(&unit->format), target = CALLS_AHEAD * unit->frames;
        uint32_t waiting = unit->device ? audio_waiting(unit->device) / size : 0;
        if (waiting && waiting + unit->frames > target) {
            uint32_t extra = waiting + unit->frames - target, least = (uint32_t)(unit->format.mSampleRate / 1000);
            wait_for_frames(unit, extra > least ? extra : least);
            continue;
        }
        ask_program(unit);
        if (!unit->is_running) continue;
        unit->time += unit->frames;
        if (unit->device) {
            audio_write(unit->device, unit->mixed, unit->frames * size);
        } else {
            wait_for_frames(unit, unit->frames); // the time goes by all the same
        }
    }
    pthread_mutex_unlock(&unit->lock);
    return NULL;
}

// The program is not called any more after this, except when it is the one that asks.
static void stop(AudioUnit unit) {
    if (unit->is_running && unit->device) {
        audio_pause(unit->device, YES);
        audio_clear(unit->device);
    }
    unit->is_running = NO;
    pthread_cond_broadcast(&unit->changed);
    while (unit->is_calling && unit->thread != pthread_self()) pthread_cond_wait(&unit->changed, &unit->lock);
}
static void uninitialize(AudioUnit unit) {
    stop(unit);
    if (unit->device) audio_close(unit->device);
    unit->device = 0;
    unit->is_initialized = NO;
}
static void free_unit(AudioUnit unit) {
    free(unit->samples);
    free(unit->mixed);
    pthread_mutex_destroy(&unit->lock);
    pthread_cond_destroy(&unit->changed);
    free(unit);
}

// ---- Finding and making ----

// FMOD stops and disposes of a unit that it has not made yet, so NULL is only an error.

static BOOL matches(uint32_t wanted, uint32_t own) { return !wanted || wanted == own; }

AudioComponent AudioComponentFindNext(AudioComponent after, const AudioComponentDescription *wanted) {
    const AudioComponentDescription *own = &remote_io.description;
    BOOL is_wanted = matches(wanted->componentType, own->componentType) && matches(wanted->componentSubType, own->componentSubType) &&
                     matches(wanted->componentManufacturer, own->componentManufacturer);
    return !after && is_wanted ? &remote_io : NULL;
}
uint32_t AudioComponentCount(const AudioComponentDescription *wanted) { return AudioComponentFindNext(NULL, wanted) != NULL; }
OSStatus AudioComponentGetDescription(AudioComponent component, AudioComponentDescription *result) {
    if (!component) return kAudio_ParamError;
    *result = component->description;
    return 0;
}
AudioComponent AudioComponentInstanceGetComponent(AudioUnit unit) { return unit ? &remote_io : NULL; }

OSStatus AudioComponentInstanceNew(AudioComponent component, AudioUnit *result) {
    if (!component) return kAudio_ParamError;
    AudioUnit unit = calloc(1, sizeof *unit);
    unit->lock = (pthread_mutex_t)PTHREAD_MUTEX_INITIALIZER;
    unit->changed = (pthread_cond_t)PTHREAD_COND_INITIALIZER;
    unit->format = (AudioStreamBasicDescription){
        44100, kAudioFormatLinearPCM,
        kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved, 4, 1, 4, 2, 32, 0,
    };
    unit->maximum_frames = 1024;
    unit->plays = 1;
    *result = unit;
    return 0;
}
OSStatus AudioComponentInstanceDispose(AudioUnit unit) {
    if (!unit) return kAudio_ParamError;
    pthread_mutex_lock(&unit->lock);
    uninitialize(unit);
    unit->is_disposed = YES;
    pthread_cond_broadcast(&unit->changed);
    BOOL has_thread = unit->has_thread;
    pthread_t thread = unit->thread;
    pthread_mutex_unlock(&unit->lock);
    if (has_thread) pthread_join(thread, NULL);
    free_unit(unit);
    return 0;
}

// ---- Playing ----

OSStatus AudioUnitInitialize(AudioUnit unit) {
    if (!unit) return kAudio_ParamError;
    OSStatus status = 0;
    pthread_mutex_lock(&unit->lock);
    if (!unit->is_initialized) {
        const AudioStreamBasicDescription *format = &unit->format;
        uint32_t frames = sound_frames(format->mSampleRate);
        while (frames > unit->maximum_frames && frames > 64) frames /= 2;
        uint32_t size = frames * frame_size(format);
        free(unit->samples);
        free(unit->mixed);
        unit->samples = malloc(size);
        unit->mixed = malloc(size);
        unit->frames = frames;
        unit->time = 0;
        unit->device = unit->plays ? audio_open((int)format->mSampleRate, sound_format(format), (uint8_t)format->mChannelsPerFrame,
                                                (uint16_t)frames)
                                   : 0;
        if (unit->plays && !unit->device) NSLog(@"this computer has no sound output, so nothing will be heard");
        if (!unit->has_thread) unit->has_thread = !pthread_create(&unit->thread, NULL, run, unit);
        unit->is_initialized = unit->has_thread;
        if (!unit->has_thread) {
            uninitialize(unit);
            status = kAudioUnitErr_FailedInitialization;
        }
    }
    pthread_mutex_unlock(&unit->lock);
    return status;
}
OSStatus AudioUnitUninitialize(AudioUnit unit) {
    if (!unit) return kAudio_ParamError;
    pthread_mutex_lock(&unit->lock);
    uninitialize(unit);
    pthread_mutex_unlock(&unit->lock);
    return 0;
}
OSStatus AudioOutputUnitStart(AudioUnit unit) {
    if (!unit) return kAudio_ParamError;
    pthread_mutex_lock(&unit->lock);
    OSStatus status = unit->is_initialized ? 0 : kAudioUnitErr_Uninitialized;
    if (!status && !unit->is_running) {
        unit->is_running = YES;
        if (unit->device) audio_pause(unit->device, NO);
        pthread_cond_broadcast(&unit->changed);
    }
    pthread_mutex_unlock(&unit->lock);
    return status;
}
OSStatus AudioOutputUnitStop(AudioUnit unit) {
    if (!unit) return kAudio_ParamError;
    pthread_mutex_lock(&unit->lock);
    stop(unit);
    pthread_mutex_unlock(&unit->lock);
    return 0;
}
// This gets sound from the microphone.
OSStatus AudioUnitRender(AudioUnit unit, uint32_t *flags, const AudioTimeStamp *time, uint32_t element, uint32_t frames,
                         AudioBufferList *list) {
    return kAudioUnitErr_CannotDoInCurrentContext;
}

// ---- Settings ----

// The size of a property, or an error if the unit does not have it there.
static OSStatus find_property(uint32_t property, uint32_t scope, uint32_t element, uint32_t *size) {
    BOOL is_input = property == kAudioOutputUnitProperty_EnableIO && scope == kAudioUnitScope_Input && element == INPUT;
    switch (property) {
    case kAudioUnitProperty_StreamFormat: *size = sizeof(AudioStreamBasicDescription); break;
    case kAudioUnitProperty_SetRenderCallback: *size = sizeof(AURenderCallbackStruct); break;
    case kAudioUnitProperty_MaximumFramesPerSlice:
    case kAudioOutputUnitProperty_IsRunning:
    case kAudioOutputUnitProperty_EnableIO: *size = sizeof(uint32_t); break;
    default: return kAudioUnitErr_InvalidProperty;
    }
    if (scope > kAudioUnitScope_Output) return kAudioUnitErr_InvalidScope;
    return element == OUTPUT || is_input ? 0 : kAudioUnitErr_InvalidElement;
}
OSStatus AudioUnitGetPropertyInfo(AudioUnit unit, uint32_t property, uint32_t scope, uint32_t element, uint32_t *size,
                                  unsigned char *is_writable) {
    if (!unit) return kAudio_ParamError;
    uint32_t own = 0;
    OSStatus status = find_property(property, scope, element, &own);
    if (status) return status;
    if (size) *size = own;
    if (is_writable) {
        BOOL is_device = property == kAudioUnitProperty_StreamFormat && scope == kAudioUnitScope_Output;
        *is_writable = property != kAudioOutputUnitProperty_IsRunning && !is_device;
    }
    return 0;
}

static OSStatus set_property(AudioUnit unit, uint32_t property, uint32_t element, const void *data) {
    uint32_t number = 0;
    switch (property) {
    case kAudioUnitProperty_StreamFormat: {
        const AudioStreamBasicDescription *format = data;
        if (unit->is_initialized) return kAudioUnitErr_Initialized;
        if (!sound_format(format)) return kAudioUnitErr_FormatNotSupported;
        unit->format = *format;
        return 0;
    }
    case kAudioUnitProperty_SetRenderCallback: unit->callback = *(const AURenderCallbackStruct *)data; return 0;
    case kAudioUnitProperty_MaximumFramesPerSlice:
        if (unit->is_initialized) return kAudioUnitErr_Initialized;
        unit->maximum_frames = *(const uint32_t *)data;
        return 0;
    default: // kAudioOutputUnitProperty_EnableIO
        number = *(const uint32_t *)data;
        if (unit->is_initialized) return kAudioUnitErr_Initialized;
        if (element == INPUT) return number ? kAudioUnitErr_InvalidPropertyValue : 0;
        unit->plays = number != 0;
        return 0;
    }
}
OSStatus AudioUnitSetProperty(AudioUnit unit, uint32_t property, uint32_t scope, uint32_t element, const void *data, uint32_t size) {
    uint32_t own = 0;
    unsigned char is_writable = 0;
    OSStatus status = AudioUnitGetPropertyInfo(unit, property, scope, element, &own, &is_writable);
    if (status) return status;
    if (!is_writable) return kAudioUnitErr_PropertyNotWritable;
    if (!data || size < own) return kAudioUnitErr_InvalidPropertyValue;
    pthread_mutex_lock(&unit->lock);
    status = set_property(unit, property, element, data);
    pthread_mutex_unlock(&unit->lock);
    return status;
}
OSStatus AudioUnitGetProperty(AudioUnit unit, uint32_t property, uint32_t scope, uint32_t element, void *data, uint32_t *size) {
    if (!unit) return kAudio_ParamError;
    uint32_t own = 0;
    OSStatus status = find_property(property, scope, element, &own);
    if (status) return status;
    if (!data || *size < own) return kAudioUnitErr_InvalidPropertyValue;
    *size = own;
    pthread_mutex_lock(&unit->lock);
    uint32_t is_running = unit->is_running, plays = element == OUTPUT && unit->plays;
    const void *from = property == kAudioUnitProperty_StreamFormat        ? (const void *)&unit->format
                       : property == kAudioUnitProperty_SetRenderCallback ? (const void *)&unit->callback
                       : property == kAudioOutputUnitProperty_IsRunning   ? &is_running
                       : property == kAudioOutputUnitProperty_EnableIO    ? &plays
                                                                          : &unit->maximum_frames;
    memcpy(data, from, own);
    pthread_mutex_unlock(&unit->lock);
    return 0;
}
