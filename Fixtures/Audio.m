// Idunn's AudioToolbox and AVFAudio: audio queues as programs use them. The first
// argument chooses the part. "run-loop" and "thread" play a known row of numbers,
// which Tests/Audio.rs finds in what the host's SDL2 writes. Returns 42, or 1 after
// printing the line of the check that failed.
#include "../Source/AudioToolbox/AudioToolbox.h"
#include "../Source/AVFAudio/AVFAudio.h"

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
    CHECK([session setActive:YES error:&error] && ![session setCategory:@"none" error:&error] && error.code == -50);
}

int main(int count, char **arguments) {
    @autoreleasepool {
        CHECK(count == 2);
        switch (arguments[1][0]) {
        case 'r': play_in_thread(); break;
        case 't': play(NO); break;
        default: check_the_rest(); break;
        }
    }
    return 42;
}
