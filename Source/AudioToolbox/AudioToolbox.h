// Idunn's AudioToolbox: audio queues that play sound. It is a clean-room
// implementation: names and behavior come from Apple's public documentation, and
// layouts and numbers from the openly licensed bindings objc2-audio-toolbox and
// objc2-core-audio-types.
#pragma once

#include "../Foundation/Foundation.h"
#include "Host.h"

typedef int OSStatus;
typedef struct {
    double mSampleRate;
    uint32_t mFormatID, mFormatFlags, mBytesPerPacket, mFramesPerPacket, mBytesPerFrame, mChannelsPerFrame, mBitsPerChannel,
        mReserved;
} AudioStreamBasicDescription;
enum { kAudioFormatLinearPCM = 'lpcm' };
enum {
    kAudioFormatFlagIsFloat = 1,
    kAudioFormatFlagIsBigEndian = 1 << 1,
    kAudioFormatFlagIsSignedInteger = 1 << 2,
    kAudioFormatFlagIsPacked = 1 << 3,
    kAudioFormatFlagIsNonInterleaved = 1 << 5,
};
typedef struct {
    double mSampleTime;
    unsigned long long mHostTime;
    double mRateScalar;
    unsigned long long mWordClockTime;
    uint32_t mSMPTETime[6];
    uint32_t mFlags, mReserved;
} AudioTimeStamp;
enum { kAudioTimeStampSampleTimeValid = 1 };

typedef struct AudioQueue *AudioQueueRef;
typedef struct {
    uint32_t mAudioDataBytesCapacity;
    void *mAudioData;
    uint32_t mAudioDataByteSize;
    void *mUserData;
    uint32_t mPacketDescriptionCapacity;
    void *mPacketDescriptions;
    uint32_t mPacketDescriptionCount;
} *AudioQueueBufferRef;
typedef void AudioQueueOutputCallback(void *user, AudioQueueRef queue, AudioQueueBufferRef buffer);
typedef void AudioQueuePropertyListener(void *user, AudioQueueRef queue, uint32_t property);
typedef struct {
    uint32_t mID;
    float mValue;
} AudioQueueParameterEvent;

enum {
    kAudioFormatUnsupportedDataFormatError = 'fmt?',
    kAudioQueueErr_InvalidBuffer = -66687,
    kAudioQueueErr_BufferEmpty = -66686,
    kAudioQueueErr_InvalidProperty = -66684,
    kAudioQueueErr_InvalidPropertySize = -66683,
    kAudioQueueErr_InvalidParameter = -66682,
    kAudioQueueErr_InvalidDevice = -66680,
    kAudioQueueErr_BufferInQueue = -66679,
    kAudioQueueErr_BufferEnqueuedTwice = -66666,
};
enum {
    kAudioQueueProperty_IsRunning = 'aqrn',
    kAudioQueueProperty_CurrentDevice = 'aqcd',
    kAudioQueueProperty_StreamDescription = 'aqft',
    kAudioQueueProperty_ChannelLayout = 'aqcl',
    kAudioQueueProperty_EnableLevelMetering = 'aqme',
    kAudioQueueProperty_EnableTimePitch = 'q_tp',
};
enum { kAudioQueueParam_Volume = 1, kAudioQueueParam_Pan = 13, PARAMETER_COUNT };

EXPORT OSStatus AudioQueueNewOutput(const AudioStreamBasicDescription *format, AudioQueueOutputCallback *callback, void *user,
                                    NSRunLoop *loop, NSString *mode, uint32_t flags, AudioQueueRef *result);
EXPORT OSStatus AudioQueueNewInput(const AudioStreamBasicDescription *format, void *callback, void *user, NSRunLoop *loop,
                                   NSString *mode, uint32_t flags, AudioQueueRef *result);
EXPORT OSStatus AudioQueueDispose(AudioQueueRef queue, unsigned char immediate);
EXPORT OSStatus AudioQueueAllocateBuffer(AudioQueueRef queue, uint32_t size, AudioQueueBufferRef *result);
EXPORT OSStatus AudioQueueFreeBuffer(AudioQueueRef queue, AudioQueueBufferRef buffer);
EXPORT OSStatus AudioQueueEnqueueBuffer(AudioQueueRef queue, AudioQueueBufferRef buffer, uint32_t count, const void *packets);
EXPORT OSStatus AudioQueueStart(AudioQueueRef queue, const AudioTimeStamp *time);
EXPORT OSStatus AudioQueuePrime(AudioQueueRef queue, uint32_t frames, uint32_t *prepared);
EXPORT OSStatus AudioQueuePause(AudioQueueRef queue);
EXPORT OSStatus AudioQueueStop(AudioQueueRef queue, unsigned char immediate);
EXPORT OSStatus AudioQueueFlush(AudioQueueRef queue);
EXPORT OSStatus AudioQueueReset(AudioQueueRef queue);
EXPORT OSStatus AudioQueueSetParameter(AudioQueueRef queue, uint32_t parameter, float value);
EXPORT OSStatus AudioQueueGetParameter(AudioQueueRef queue, uint32_t parameter, float *value);
EXPORT OSStatus AudioQueueSetProperty(AudioQueueRef queue, uint32_t property, const void *data, uint32_t size);
EXPORT OSStatus AudioQueueGetProperty(AudioQueueRef queue, uint32_t property, void *data, uint32_t *size);
EXPORT OSStatus AudioQueueGetPropertySize(AudioQueueRef queue, uint32_t property, uint32_t *size);
EXPORT OSStatus AudioQueueAddPropertyListener(AudioQueueRef queue, uint32_t property, AudioQueuePropertyListener *listener,
                                              void *user);
EXPORT OSStatus AudioQueueRemovePropertyListener(AudioQueueRef queue, uint32_t property, AudioQueuePropertyListener *listener,
                                                 void *user);
EXPORT OSStatus AudioQueueGetCurrentTime(AudioQueueRef queue, void *timeline, AudioTimeStamp *time, unsigned char *is_broken);
