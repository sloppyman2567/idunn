// Idunn's AudioToolbox and AVFAudio: audio queues and units as programs use them.
// The first argument chooses the part. All but "others" play a known row of numbers,
// which Tests/Audio.rs finds in what the host's SDL2 writes. Returns 42, or 1 after
// printing the line of the check that failed.
#include "../Source/Frameworks/AudioToolbox/AudioToolbox.h"
#include "../Source/Frameworks/AVFAudio/AVFAudio.h"

int printf(const char *pattern, ...);
void exit(int code);
unsigned usleep(unsigned microseconds);
int CFRunLoopRunInMode(NSString *mode, double seconds, BOOL returns_after_source);

#define CHECK(...)                                                                                                     \
    do {                                                                                                               \
        if (!(__VA_ARGS__)) {                                                                                          \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                                           \
            exit(1);                                                                                                   \
        }                                                                                                              \
    } while (0)

enum { RATE = 48000, FRAMES = 1000, ALL = 12 * FRAMES };
static const AudioStreamBasicDescription format = {
    RATE, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 4, 1, 4, 2, 16, 0,
};
struct sound {
    int next, calls;
    NSThread *thread; // that has to get the calls, or nil
    BOOL is_stopped;
};

// 1, 2, 3 on the left and the same below zero on the right.
static void fill(void *user, AudioQueueRef queue, AudioQueueBufferRef buffer) {
    struct sound *sound = user;
    __atomic_add_fetch(&sound->calls, 1, __ATOMIC_ACQ_REL);
    if (sound->thread) CHECK([NSThread currentThread] == sound->thread);
    if (sound->next == ALL) return;
    short *samples = buffer->mAudioData;
    for (int i = 0; i < FRAMES; i++) {
        sound->next++;
        samples[2 * i] = (short)sound->next;
        samples[2 * i + 1] = (short)-sound->next;
    }
    buffer->mAudioDataByteSize = FRAMES * 4;
    CHECK(AudioQueueEnqueueBuffer(queue, buffer, 0, NULL) == 0);
    if (sound->next == ALL) CHECK(AudioQueueStop(queue, NO) == 0);
}
static void running_changed(void *user, AudioQueueRef queue, uint32_t property) {
    uint32_t is_running, size = sizeof is_running;
    CHECK(property == kAudioQueueProperty_IsRunning && AudioQueueGetProperty(queue, property, &is_running, &size) == 0);
    if (!is_running) __atomic_store_n(&((struct sound *)user)->is_stopped, YES, __ATOMIC_RELEASE);
}

static void play(BOOL has_run_loop) {
    struct sound sound = {.thread = has_run_loop ? [NSThread currentThread] : nil};
    AudioQueueRef queue;
    NSRunLoop *loop = has_run_loop ? [NSRunLoop currentRunLoop] : nil;
    CHECK(AudioQueueNewOutput(&format, fill, &sound, loop, has_run_loop ? NSDefaultRunLoopMode : nil, 0, &queue) == 0);
    CHECK(AudioQueueAddPropertyListener(queue, kAudioQueueProperty_IsRunning, running_changed, &sound) == 0);
    for (int i = 0; i < 3; i++) {
        AudioQueueBufferRef buffer;
        CHECK(AudioQueueAllocateBuffer(queue, FRAMES * 4, &buffer) == 0 && buffer->mAudioDataBytesCapacity == FRAMES * 4);
        CHECK(AudioQueueEnqueueBuffer(queue, buffer, 0, NULL) == kAudioQueueErr_BufferEmpty);
        fill(&sound, queue, buffer);
        CHECK(AudioQueueEnqueueBuffer(queue, buffer, 0, NULL) == kAudioQueueErr_BufferEnqueuedTwice);
        CHECK(AudioQueueFreeBuffer(queue, buffer) == kAudioQueueErr_BufferInQueue);
    }
    CHECK(AudioQueueStart(queue, NULL) == 0);
    NSDate *start = [NSDate date];
    while (!__atomic_load_n(&sound.is_stopped, __ATOMIC_ACQUIRE)) {
        CHECK(-start.timeIntervalSinceNow < 20);
        // The queue keeps the loop waiting, although it has nothing else.
        if (has_run_loop) {
            enum { TIMED_OUT = 3 };
            CHECK(CFRunLoopRunInMode(NSDefaultRunLoopMode, 0.02, NO) == TIMED_OUT);
        } else {
            usleep(5000);
        }
    }
    AudioTimeStamp time;
    CHECK(AudioQueueGetCurrentTime(queue, NULL, &time, NULL) == 0 && time.mSampleTime == ALL);
    CHECK(AudioQueueDispose(queue, YES) == 0);
}
static void play_in_thread(void) {
    __block BOOL is_done = NO;
    [NSThread detachNewThreadWithBlock:^{
        play(YES);
        __atomic_store_n(&is_done, YES, __ATOMIC_RELEASE);
    }];
    while (!__atomic_load_n(&is_done, __ATOMIC_ACQUIRE)) usleep(5000);
}

static void count(void *user, AudioQueueRef queue, AudioQueueBufferRef buffer) {
    __atomic_add_fetch((int *)user, 1, __ATOMIC_ACQ_REL);
}
static void check_the_rest(void) {
    AudioQueueRef queue;
    AudioStreamBasicDescription other = format;
    other.mFormatID = 'aac ';
    CHECK(AudioQueueNewOutput(&other, count, NULL, nil, nil, 0, &queue) == kAudioFormatUnsupportedDataFormatError);
    CHECK(AudioQueueNewInput(&format, count, NULL, nil, nil, 0, &queue) == kAudioQueueErr_InvalidDevice);

    // Stopping gives back every buffer, also the one that plays.
    int calls = 0;
    CHECK(AudioQueueNewOutput(&format, count, &calls, nil, nil, 0, &queue) == 0);
    AudioQueueBufferRef buffers[2];
    for (int i = 0; i < 2; i++) {
        CHECK(AudioQueueAllocateBuffer(queue, RATE * 4 * 5, &buffers[i]) == 0);
        buffers[i]->mAudioDataByteSize = RATE * 4 * 5; // five seconds
        CHECK(AudioQueueEnqueueBuffer(queue, buffers[i], 0, NULL) == 0);
    }
    CHECK(AudioQueueStart(queue, NULL) == 0);
    usleep(50000);
    CHECK(!calls && AudioQueuePause(queue) == 0);
    AudioTimeStamp first, second;
    usleep(50000);
    AudioQueueGetCurrentTime(queue, NULL, &first, NULL);
    usleep(100000);
    AudioQueueGetCurrentTime(queue, NULL, &second, NULL);
    CHECK(first.mSampleTime == second.mSampleTime && first.mSampleTime < RATE);
    CHECK(AudioQueueStop(queue, YES) == 0 && calls == 2);
    CHECK(AudioQueueEnqueueBuffer(queue, buffers[0], 0, NULL) == 0 && AudioQueueReset(queue) == 0 && calls == 3);
    CHECK(AudioQueueFreeBuffer(queue, buffers[0]) == 0 && AudioQueueFreeBuffer(queue, buffers[0]) == kAudioQueueErr_InvalidBuffer);
    float volume = 0;
    CHECK(AudioQueueGetParameter(queue, kAudioQueueParam_Volume, &volume) == 0 && volume == 1);
    CHECK(AudioQueueEnqueueBuffer(queue, buffers[1], 0, NULL) == 0 && AudioQueueStart(queue, NULL) == 0);
    CHECK(AudioQueueDispose(queue, YES) == 0); // without waiting for the five seconds
    CHECK(calls == 3);

    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *error;
    CHECK([session.category isEqualToString:AVAudioSessionCategorySoloAmbient]);
    CHECK([session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:1 error:&error]);
    CHECK([session.category isEqualToString:AVAudioSessionCategoryPlayback] && session.categoryOptions == 1);
    AVAudioSessionRouteDescription *route = session.currentRoute;
    AVAudioSessionPortDescription *port = route.outputs.firstObject;
    CHECK(route.outputs.count == 1 && !route.inputs.count && !session.availableInputs.count);
    CHECK([port.portType isEqualToString:AVAudioSessionPortBuiltInSpeaker] && port.portName.length && !port.dataSources);
    CHECK(port.channels.count == (NSUInteger)session.outputNumberOfChannels);
    for (AVAudioSessionChannelDescription *channel in port.channels) CHECK([channel.owningPortUID isEqualToString:port.UID]);
    CHECK([session setActive:YES error:&error] && ![session setCategory:@"none" error:&error] && error.code == -50);
}

// ---- Audio units ----

struct unit_sound {
    int next;
    BOOL is_float;
    double time;
};
static OSStatus render(void *user, uint32_t *flags, const AudioTimeStamp *time, uint32_t element, uint32_t frames, AudioBufferList *list) {
    struct unit_sound *sound = user;
    CHECK(element == 0 && frames && time->mFlags & kAudioTimeStampSampleTimeValid && time->mSampleTime == sound->time);
    CHECK(list->mNumberBuffers == (sound->is_float ? 2 : 1) && list->mBuffers[0].mDataByteSize == frames * 4);
    sound->time += frames;
    int next = sound->next;
    if (next == ALL) *flags |= kAudioUnitRenderAction_OutputIsSilence;
    for (uint32_t i = 0; i < frames && next < ALL; i++) {
        next++;
        if (sound->is_float) {
            ((float *)list->mBuffers[0].mData)[i] = (float)next / 32768;
            ((float *)list->mBuffers[1].mData)[i] = (float)-next / 32768;
        } else {
            ((short *)list->mBuffers[0].mData)[2 * i] = (short)next;
            ((short *)list->mBuffers[0].mData)[2 * i + 1] = (short)-next;
        }
    }
    __atomic_store_n(&sound->next, next, __ATOMIC_RELEASE);
    return 0;
}
static void play_unit(BOOL is_float) {
    AudioComponentDescription wanted = {kAudioUnitType_Output, kAudioUnitSubType_RemoteIO, kAudioUnitManufacturer_Apple, 0, 0};
    AudioComponent component = AudioComponentFindNext(NULL, &wanted);
    CHECK(component && !AudioComponentFindNext(component, &wanted));
    wanted.componentSubType = 'none';
    CHECK(!AudioComponentFindNext(NULL, &wanted));
    AudioUnit unit = NULL;
    CHECK(AudioOutputUnitStop(unit) == kAudio_ParamError && AudioUnitUninitialize(unit) == kAudio_ParamError);
    CHECK(AudioComponentInstanceDispose(unit) == kAudio_ParamError);
    CHECK(AudioComponentInstanceNew(component, &unit) == 0 && AudioOutputUnitStart(unit) == kAudioUnitErr_Uninitialized);

    AudioStreamBasicDescription own = format, got;
    if (is_float) {
        own = (AudioStreamBasicDescription){RATE, kAudioFormatLinearPCM, 0, 4, 1, 4, 2, 32, 0};
        own.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved;
    }
    uint32_t size = sizeof own, one = 1;
    CHECK(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &own, size) == 0);
    CHECK(AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &got, &size) == 0 && !memcmp(&got, &own, size));
    CHECK(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &own, size) == kAudioUnitErr_PropertyNotWritable);
    CHECK(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &own, 8) == kAudioUnitErr_InvalidPropertyValue);
    CHECK(AudioUnitSetProperty(unit, 9999, kAudioUnitScope_Global, 0, &one, 4) == kAudioUnitErr_InvalidProperty);
    // There is no microphone.
    CHECK(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &one, 4) == kAudioUnitErr_InvalidPropertyValue);
    got.mFormatID = 'aac ';
    CHECK(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &got, size) == kAudioUnitErr_FormatNotSupported);

    struct unit_sound sound = {.is_float = is_float};
    AURenderCallbackStruct callback = {render, &sound};
    CHECK(AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Global, 0, &callback, sizeof callback) == 0);
    CHECK(AudioUnitInitialize(unit) == 0 && AudioUnitInitialize(unit) == 0);
    CHECK(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &own, size) == kAudioUnitErr_Initialized);
    NSDate *start = [NSDate date];
    CHECK(AudioOutputUnitStart(unit) == 0);
    while (__atomic_load_n(&sound.next, __ATOMIC_ACQUIRE) < ALL) {
        CHECK(-start.timeIntervalSinceNow < 20);
        usleep(5000);
    }
    CHECK(-start.timeIntervalSinceNow > 0.1); // as fast as the sound, not faster
    usleep(300000);
    CHECK(AudioOutputUnitStop(unit) == 0);
    double time = sound.time; // no calls after it stopped
    usleep(100000);
    CHECK(sound.time == time && AudioOutputUnitStart(unit) == 0);
    CHECK(AudioComponentInstanceDispose(unit) == 0); // while it plays
}

int main(int count, char **arguments) {
    @autoreleasepool {
        CHECK(count == 2);
        switch (arguments[1][0]) {
        case 'r': play_in_thread(); break;
        case 't': play(NO); break;
        case 'u': play_unit(NO); break;
        case 'f': play_unit(YES); break;
        default: check_the_rest(); break;
        }
    }
    return 42;
}
