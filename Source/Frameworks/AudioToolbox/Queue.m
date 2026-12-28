// Audio queues. A program fills buffers and enqueues them. A thread for each queue
// hands them to the host in small pieces, and gives each one back when it is used.
#include "AudioToolbox.h"
#include "../../Libraries/LibSystem/Pthread.h"

struct queue_buffer {
    __typeof__(*(AudioQueueBufferRef)0) shared; // what the program sees
    struct queue_buffer *next, *next_waiting;
    BOOL is_waiting;
};
struct listener {
    uint32_t property;
    AudioQueuePropertyListener *call;
    void *user;
};

@interface IdunnAudioQueue : NSObject {
    @package
    pthread_mutex_t lock; // for everything below, but never held while the program is called
    pthread_cond_t changed;
    enum { STOPPED, PAUSED, RUNNING } state;
    BOOL ends_when_empty, is_disposed, is_over;
    AudioStreamBasicDescription format;
    AudioQueueOutputCallback *callback;
    void *user;
    NSRunLoop *run_loop; // nil: the queue's own thread calls the program
    NSString *mode;
    struct queue_buffer *buffers, *first_waiting, *last_waiting;
    unsigned resets; // to notice that the buffer that plays was taken away
    uint32_t device, piece; // of the host, and how many bytes it gets at once
    void *copy;
    unsigned long long handed_over; // bytes
    float parameters[PARAMETER_COUNT];
    struct listener listeners[8];
    pthread_t thread;
}
@end

static IdunnAudioQueue *object(AudioQueueRef queue) { return (__bridge IdunnAudioQueue *)(void *)queue; }

@implementation IdunnAudioQueue
- (AudioQueueRef)reference {
    return (AudioQueueRef)(__bridge void *)self;
}
- (void)dealloc {
    for (struct queue_buffer *buffer = buffers, *next; buffer; buffer = next) {
        next = buffer->next;
        free(buffer->shared.mAudioData);
        free(buffer);
    }
    free(copy);
    pthread_mutex_destroy(&lock);
    pthread_cond_destroy(&changed);
}

// ---- Calls to the program, without the lock ----

// A queue that is disposed of calls nobody.
- (void)call:(void (^)(void))block {
    NSRunLoop *loop;
    pthread_mutex_lock(&lock);
    loop = run_loop;
    BOOL is_silent = is_disposed;
    pthread_mutex_unlock(&lock);
    if (is_silent) return;
    if (!loop) return block();
    [loop performInModes:@[mode] block:^{
        pthread_mutex_lock(&self->lock);
        BOOL is_late = self->is_disposed;
        pthread_mutex_unlock(&self->lock);
        if (!is_late) block();
    }];
}
- (void)giveBack:(struct queue_buffer *)buffer {
    [self call:^{ self->callback(self->user, self.reference, &buffer->shared); }];
}
- (void)tellListeners:(uint32_t)property {
    struct listener all[8];
    pthread_mutex_lock(&lock);
    memcpy(all, listeners, sizeof all);
    pthread_mutex_unlock(&lock);
    for (int i = 0; i < 8; i++) {
        struct listener one = all[i];
        if (one.call && one.property == property) [self call:^{ one.call(one.user, self.reference, property); }];
    }
}

// ---- The thread, with the lock except where it waits ----

- (void)wait:(double)seconds {
    struct { long seconds, nanoseconds; } time = {(long)seconds, (long)((seconds - (double)(long)seconds) * 1e9)};
    pthread_cond_timedwait_relative_np(&changed, &lock, (const void *)&time);
}
- (double)secondsOf:(uint32_t)bytes {
    return bytes / (format.mSampleRate * format.mBytesPerFrame);
}
// Samples of the kinds that are common, as loud as the program wants.
- (const void *)louder:(const void *)bytes size:(uint32_t)size {
    float volume = parameters[kAudioQueueParam_Volume];
    if (volume == 1 || format.mFormatFlags & kAudioFormatFlagIsBigEndian) return bytes;
    BOOL is_float = format.mFormatFlags & kAudioFormatFlagIsFloat;
    if (is_float && format.mBitsPerChannel == 32) {
        for (uint32_t i = 0; i < size / 4; i++) ((float *)copy)[i] = ((const float *)bytes)[i] * volume;
    } else if (!is_float && format.mBitsPerChannel == 16) {
        for (uint32_t i = 0; i < size / 2; i++) {
            float sample = (float)((const short *)bytes)[i] * volume;
            ((short *)copy)[i] = (short)(sample > 32767 ? 32767 : sample < -32768 ? -32768 : sample);
        }
    } else {
        return bytes;
    }
    return copy;
}
- (void)playBuffer:(struct queue_buffer *)buffer {
    unsigned number = resets;
    uint32_t size = buffer->shared.mAudioDataByteSize, done = 0;
    size -= size % format.mBytesPerFrame;
    while (done < size && resets == number) {
        if (state != RUNNING) {
            pthread_cond_wait(&changed, &lock);
            continue;
        }
        uint32_t part = size - done < piece ? size - done : piece;
        if (device) {
            // One piece plays, and one waits.
            if (audio_waiting(device) > piece) {
                [self wait:[self secondsOf:piece] / 4];
                continue;
            }
            audio_write(device, [self louder:(const char *)buffer->shared.mAudioData + done size:part], part);
        } else {
            // Without a device the time goes by all the same.
            [self wait:[self secondsOf:part]];
            if (resets != number) return;
        }
        done += part;
        handed_over += part;
    }
}
- (void)run {
    pthread_mutex_lock(&lock);
    for (;;) {
        if (state == RUNNING && first_waiting) {
            struct queue_buffer *buffer = first_waiting;
            unsigned number = resets;
            [self playBuffer:buffer];
            if (resets != number) continue; // it was given back already
            first_waiting = buffer->next_waiting;
            if (!first_waiting) last_waiting = NULL;
            buffer->is_waiting = NO;
            pthread_mutex_unlock(&lock);
            @autoreleasepool {
                [self giveBack:buffer];
            }
            pthread_mutex_lock(&lock);
        } else if (state == RUNNING && ends_when_empty && device && audio_waiting(device)) {
            [self wait:[self secondsOf:piece] / 4];
        } else if (state == RUNNING && ends_when_empty) {
            state = STOPPED;
            ends_when_empty = NO;
            if (device) audio_pause(device, YES);
            pthread_mutex_unlock(&lock);
            @autoreleasepool {
                [self tellListeners:kAudioQueueProperty_IsRunning];
            }
            pthread_mutex_lock(&lock);
        } else if (is_disposed) {
            break;
        } else {
            pthread_cond_wait(&changed, &lock);
        }
    }
    if (device) audio_close(device);
    device = 0;
    is_over = YES;
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&lock);
}
static void *run(void *argument) {
    pthread_setname_np("audio queue");
    IdunnAudioQueue *queue = (__bridge_transfer IdunnAudioQueue *)argument;
    [queue run];
    return NULL;
}

// Take all waiting buffers away. The program gets them back.
- (void)reset {
    pthread_mutex_lock(&lock);
    resets++;
    struct queue_buffer *buffer = first_waiting;
    first_waiting = last_waiting = NULL;
    for (struct queue_buffer *one = buffer; one; one = one->next_waiting) one->is_waiting = NO;
    if (device) audio_clear(device);
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&lock);
    while (buffer) {
        struct queue_buffer *next = buffer->next_waiting; // before the program uses it again
        [self giveBack:buffer];
        buffer = next;
    }
}
@end

// ---- Making and ending ----

uint16_t sound_format(const AudioStreamBasicDescription *format) {
    uint32_t kind = format->mFormatFlags, bits = format->mBitsPerChannel, channels = format->mChannelsPerFrame;
    uint32_t together = kind & kAudioFormatFlagIsNonInterleaved ? 1 : channels;
    BOOL is_float = kind & kAudioFormatFlagIsFloat, is_signed = is_float || kind & kAudioFormatFlagIsSignedInteger;
    BOOL is_known = is_float ? bits == 32 : bits == 8 || bits == 16 || (bits == 32 && is_signed);
    // Compressed sound would need decoders.
    if (format->mFormatID != kAudioFormatLinearPCM || !is_known || !channels || channels > 8 ||
        format->mBytesPerFrame != together * bits / 8 || !(format->mSampleRate >= 1000 && format->mSampleRate <= 384000)) {
        return 0;
    }
    uint32_t sound = bits | (is_float ? SOUND_FLOAT : 0) | (is_signed ? SOUND_SIGNED : 0);
    if (kind & kAudioFormatFlagIsBigEndian && bits > 8) sound |= SOUND_BIG_ENDIAN;
    return (uint16_t)sound;
}
uint16_t sound_frames(double rate) {
    uint16_t frames = 64;
    while (frames < rate / 50) frames *= 2;
    return frames;
}

OSStatus AudioQueueNewOutput(const AudioStreamBasicDescription *format, AudioQueueOutputCallback *callback, void *user, NSRunLoop *loop,
                             NSString *mode, uint32_t flags, AudioQueueRef *result) {
    uint16_t sound = sound_format(format);
    if (!sound || (format->mFormatFlags & kAudioFormatFlagIsNonInterleaved && format->mChannelsPerFrame > 1)) {
        return kAudioFormatUnsupportedDataFormatError;
    }
    IdunnAudioQueue *queue = [IdunnAudioQueue new];
    queue->lock = (pthread_mutex_t)PTHREAD_MUTEX_INITIALIZER;
    queue->changed = (pthread_cond_t)PTHREAD_COND_INITIALIZER;
    queue->format = *format;
    queue->callback = callback;
    queue->user = user;
    queue->run_loop = loop;
    queue->mode = mode ? [mode copy] : NSRunLoopCommonModes;
    queue->parameters[kAudioQueueParam_Volume] = 1;

    uint16_t frames = sound_frames(format->mSampleRate);
    queue->piece = frames * format->mBytesPerFrame;
    queue->copy = malloc(queue->piece);
    queue->device = audio_open((int)format->mSampleRate, sound, (uint8_t)format->mChannelsPerFrame, frames);
    if (!queue->device) NSLog(@"this computer has no sound output, so nothing will be heard");

    void *argument = (__bridge_retained void *)queue;
    if (pthread_create(&queue->thread, NULL, run, argument)) {
        if (queue->device) audio_close(queue->device);
        (void)(__bridge_transfer IdunnAudioQueue *)argument;
        return kAudioQueueErr_InvalidDevice;
    }
    pthread_detach(queue->thread);
    if (loop) idunn_hold_run_loop(loop, queue->mode, YES);
    *result = (AudioQueueRef)(__bridge_retained void *)queue;
    return 0;
}
// Idunn has no recording yet.
OSStatus AudioQueueNewInput(const AudioStreamBasicDescription *format, void *callback, void *user, NSRunLoop *loop, NSString *mode,
                            uint32_t flags, AudioQueueRef *result) {
    return kAudioQueueErr_InvalidDevice;
}
OSStatus AudioQueueDispose(AudioQueueRef reference, unsigned char immediate) {
    IdunnAudioQueue *queue = (__bridge_transfer IdunnAudioQueue *)(void *)reference;
    pthread_mutex_lock(&queue->lock);
    queue->is_disposed = YES;
    NSRunLoop *loop = queue->run_loop;
    queue->run_loop = nil;
    if (immediate || queue->state != RUNNING) {
        queue->state = STOPPED;
        queue->resets++;
    } else {
        queue->ends_when_empty = YES; // the thread plays the rest
    }
    pthread_cond_broadcast(&queue->changed);
    // The program may give up what its callback uses.
    while (immediate && !queue->is_over && queue->thread != pthread_self()) {
        pthread_cond_wait(&queue->changed, &queue->lock);
    }
    pthread_mutex_unlock(&queue->lock);
    if (loop) idunn_hold_run_loop(loop, queue->mode, NO);
    return 0;
}

// ---- Buffers ----

OSStatus AudioQueueAllocateBuffer(AudioQueueRef reference, uint32_t size, AudioQueueBufferRef *result) {
    IdunnAudioQueue *queue = object(reference);
    struct queue_buffer *buffer = calloc(1, sizeof *buffer);
    buffer->shared.mAudioDataBytesCapacity = size;
    buffer->shared.mAudioData = calloc(1, size ? size : 1);
    pthread_mutex_lock(&queue->lock);
    buffer->next = queue->buffers;
    queue->buffers = buffer;
    pthread_mutex_unlock(&queue->lock);
    *result = &buffer->shared;
    return 0;
}
EXPORT OSStatus AudioQueueAllocateBufferWithPacketDescriptions(AudioQueueRef queue, uint32_t size, uint32_t count,
                                                               AudioQueueBufferRef *result) {
    return AudioQueueAllocateBuffer(queue, size, result); // PCM has no descriptions
}
OSStatus AudioQueueFreeBuffer(AudioQueueRef reference, AudioQueueBufferRef shared) {
    IdunnAudioQueue *queue = object(reference);
    OSStatus status = kAudioQueueErr_InvalidBuffer;
    pthread_mutex_lock(&queue->lock);
    for (struct queue_buffer **at = &queue->buffers; *at; at = &(*at)->next) {
        struct queue_buffer *buffer = *at;
        if (&buffer->shared != shared) continue;
        status = kAudioQueueErr_BufferInQueue;
        if (buffer->is_waiting) break;
        *at = buffer->next;
        free(buffer->shared.mAudioData);
        free(buffer);
        status = 0;
        break;
    }
    pthread_mutex_unlock(&queue->lock);
    return status;
}
OSStatus AudioQueueEnqueueBuffer(AudioQueueRef reference, AudioQueueBufferRef shared, uint32_t count, const void *packets) {
    IdunnAudioQueue *queue = object(reference);
    struct queue_buffer *buffer = (struct queue_buffer *)shared;
    if (shared->mAudioDataByteSize > shared->mAudioDataBytesCapacity) return kAudioQueueErr_InvalidBuffer;
    if (!shared->mAudioDataByteSize) return kAudioQueueErr_BufferEmpty;
    pthread_mutex_lock(&queue->lock);
    BOOL is_waiting = buffer->is_waiting;
    if (!is_waiting) {
        buffer->is_waiting = YES;
        buffer->next_waiting = NULL;
        if (queue->last_waiting) {
            queue->last_waiting->next_waiting = buffer;
        } else {
            queue->first_waiting = buffer;
        }
        queue->last_waiting = buffer;
        pthread_cond_broadcast(&queue->changed);
    }
    pthread_mutex_unlock(&queue->lock);
    return is_waiting ? kAudioQueueErr_BufferEnqueuedTwice : 0;
}
// It starts at once, whatever the start time is.
EXPORT OSStatus AudioQueueEnqueueBufferWithParameters(AudioQueueRef queue, AudioQueueBufferRef buffer, uint32_t count,
                                                      const void *packets, uint32_t trim_start, uint32_t trim_end,
                                                      uint32_t parameter_count, const AudioQueueParameterEvent *parameters,
                                                      const AudioTimeStamp *start, AudioTimeStamp *actual) {
    if (trim_start || trim_end) return kAudioQueueErr_InvalidParameter;
    for (uint32_t i = 0; i < parameter_count; i++) AudioQueueSetParameter(queue, parameters[i].mID, parameters[i].mValue);
    if (actual) AudioQueueGetCurrentTime(queue, NULL, actual, NULL);
    return AudioQueueEnqueueBuffer(queue, buffer, count, packets);
}

// ---- Playing ----

static void set_state(IdunnAudioQueue *queue, int state) {
    pthread_mutex_lock(&queue->lock);
    BOOL was_stopped = queue->state == STOPPED;
    queue->state = state;
    if (state != PAUSED) queue->ends_when_empty = NO;
    if (queue->device) audio_pause(queue->device, state != RUNNING);
    pthread_cond_broadcast(&queue->changed);
    pthread_mutex_unlock(&queue->lock);
    if (was_stopped != (state == STOPPED)) [queue tellListeners:kAudioQueueProperty_IsRunning];
}
OSStatus AudioQueueStart(AudioQueueRef queue, const AudioTimeStamp *time) {
    set_state(object(queue), RUNNING);
    return 0;
}
OSStatus AudioQueuePrime(AudioQueueRef queue, uint32_t frames, uint32_t *prepared) {
    if (prepared) *prepared = frames;
    return 0;
}
OSStatus AudioQueuePause(AudioQueueRef queue) {
    if (object(queue)->state == RUNNING) set_state(object(queue), PAUSED);
    return 0;
}
OSStatus AudioQueueStop(AudioQueueRef reference, unsigned char immediate) {
    IdunnAudioQueue *queue = object(reference);
    pthread_mutex_lock(&queue->lock);
    BOOL plays_out = !immediate && queue->state == RUNNING;
    if (plays_out) queue->ends_when_empty = YES;
    pthread_cond_broadcast(&queue->changed);
    pthread_mutex_unlock(&queue->lock);
    if (!plays_out) {
        set_state(queue, STOPPED);
        [queue reset];
    }
    return 0;
}
OSStatus AudioQueueReset(AudioQueueRef queue) {
    [object(queue) reset];
    return 0;
}
OSStatus AudioQueueFlush(AudioQueueRef queue) {
    return 0; // nothing is held back, as there is no decoder
}

// ---- Settings ----

// Only the volume changes something.
OSStatus AudioQueueSetParameter(AudioQueueRef queue, uint32_t parameter, float value) {
    if (parameter >= PARAMETER_COUNT) return kAudioQueueErr_InvalidParameter;
    pthread_mutex_lock(&object(queue)->lock);
    object(queue)->parameters[parameter] = value;
    pthread_mutex_unlock(&object(queue)->lock);
    return 0;
}
OSStatus AudioQueueGetParameter(AudioQueueRef queue, uint32_t parameter, float *value) {
    if (parameter >= PARAMETER_COUNT) return kAudioQueueErr_InvalidParameter;
    pthread_mutex_lock(&object(queue)->lock);
    *value = object(queue)->parameters[parameter];
    pthread_mutex_unlock(&object(queue)->lock);
    return 0;
}
OSStatus AudioQueueSetProperty(AudioQueueRef queue, uint32_t property, const void *data, uint32_t size) {
    switch (property) {
    // There is one device, SDL2 knows the usual places of speakers, and nobody measures.
    case kAudioQueueProperty_CurrentDevice:
    case kAudioQueueProperty_ChannelLayout:
    case kAudioQueueProperty_EnableLevelMetering: return 0;
    default: return kAudioQueueErr_InvalidProperty;
    }
}
OSStatus AudioQueueGetPropertySize(AudioQueueRef queue, uint32_t property, uint32_t *size) {
    switch (property) {
    case kAudioQueueProperty_IsRunning: *size = sizeof(uint32_t); return 0;
    case kAudioQueueProperty_StreamDescription: *size = sizeof(AudioStreamBasicDescription); return 0;
    default: return kAudioQueueErr_InvalidProperty;
    }
}
OSStatus AudioQueueGetProperty(AudioQueueRef reference, uint32_t property, void *data, uint32_t *size) {
    IdunnAudioQueue *queue = object(reference);
    uint32_t wanted;
    OSStatus status = AudioQueueGetPropertySize(reference, property, &wanted);
    if (status) return status;
    if (*size < wanted) return kAudioQueueErr_InvalidPropertySize;
    *size = wanted;
    pthread_mutex_lock(&queue->lock);
    uint32_t is_running = queue->state != STOPPED;
    memcpy(data, property == kAudioQueueProperty_IsRunning ? (const void *)&is_running : &queue->format, wanted);
    pthread_mutex_unlock(&queue->lock);
    return 0;
}
static OSStatus change_listener(IdunnAudioQueue *queue, struct listener old, struct listener new) {
    OSStatus status = kAudioQueueErr_InvalidParameter;
    pthread_mutex_lock(&queue->lock);
    for (int i = 0; i < 8 && status; i++) {
        if (memcmp(&queue->listeners[i], &old, sizeof old)) continue;
        queue->listeners[i] = new;
        status = 0;
    }
    pthread_mutex_unlock(&queue->lock);
    return status;
}
static struct listener make_listener(uint32_t property, AudioQueuePropertyListener *call, void *user) {
    struct listener listener;
    memset(&listener, 0, sizeof listener); // the gap too, as they are compared
    listener.property = property;
    listener.call = call;
    listener.user = user;
    return listener;
}
OSStatus AudioQueueAddPropertyListener(AudioQueueRef queue, uint32_t property, AudioQueuePropertyListener *listener, void *user) {
    return change_listener(object(queue), make_listener(0, NULL, NULL), make_listener(property, listener, user));
}
OSStatus AudioQueueRemovePropertyListener(AudioQueueRef queue, uint32_t property, AudioQueuePropertyListener *listener, void *user) {
    return change_listener(object(queue), make_listener(property, listener, user), make_listener(0, NULL, NULL));
}
OSStatus AudioQueueGetCurrentTime(AudioQueueRef reference, void *timeline, AudioTimeStamp *time, unsigned char *is_broken) {
    IdunnAudioQueue *queue = object(reference);
    if (is_broken) *is_broken = 0;
    if (!time) return 0;
    *time = (AudioTimeStamp){.mRateScalar = 1, .mFlags = kAudioTimeStampSampleTimeValid};
    pthread_mutex_lock(&queue->lock);
    unsigned long long waiting = queue->device ? audio_waiting(queue->device) : 0, all = queue->handed_over;
    time->mSampleTime = (double)((all > waiting ? all - waiting : 0) / queue->format.mBytesPerFrame);
    pthread_mutex_unlock(&queue->lock);
    return 0;
}
