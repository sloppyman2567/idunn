// Idunn's AVFAudio, which AVFoundation leads to: the audio session of an iOS
// program. It is a clean-room implementation: names and behavior come from Apple's
// public documentation, and numbers from the openly licensed bindings objc2-avf-audio.
#pragma once

#include "../Foundation/Foundation.h"

#define NAME(name) extern EXPORT NSString *const name;
#include "Names.def"
#undef NAME

EXPORT @interface AVAudioSessionChannelDescription : NSObject
@property(readonly) NSString *channelName;
@property(readonly) NSString *owningPortUID;
@property(readonly) NSUInteger channelNumber;
@property(readonly) unsigned channelLabel;
@end
EXPORT @interface AVAudioSessionPortDescription : NSObject
@property(readonly) NSString *portType;
@property(readonly) NSString *portName;
@property(readonly) NSString *UID;
@property(readonly) BOOL hasHardwareVoiceCallProcessing;
@property(readonly, getter=isSpatialAudioEnabled) BOOL spatialAudioEnabled;
@property(readonly) NSArray *channels;
@property(readonly) NSArray *dataSources; // nil: there is no choice
@property(readonly) id selectedDataSource, preferredDataSource;
@end
EXPORT @interface AVAudioSessionRouteDescription : NSObject
@property(readonly) NSArray *inputs;
@property(readonly) NSArray *outputs;
@end

// It keeps what the program sets. Nothing interrupts a program on a computer, and
// recording is always refused.
EXPORT @interface AVAudioSession : NSObject
+ (AVAudioSession *)sharedInstance;
@property(readonly, copy) NSString *category;
@property(readonly, copy) NSString *mode;
@property(readonly) NSUInteger categoryOptions;
@property(readonly, copy) NSArray *availableCategories;
@property(readonly) double sampleRate;
@property(readonly) double preferredSampleRate;
@property(readonly) NSTimeInterval IOBufferDuration;
@property(readonly) NSTimeInterval preferredIOBufferDuration;
@property(readonly) NSTimeInterval outputLatency;
@property(readonly) NSTimeInterval inputLatency;
@property(readonly) NSInteger outputNumberOfChannels;
@property(readonly) NSInteger maximumOutputNumberOfChannels;
@property(readonly) NSInteger inputNumberOfChannels;
@property(readonly) float outputVolume;
@property(readonly) AVAudioSessionRouteDescription *currentRoute;
@property(readonly) NSArray *availableInputs;
@property(readonly, getter=isInputAvailable) BOOL inputAvailable;
@property(readonly, getter=isOtherAudioPlaying) BOOL otherAudioPlaying;
@property(readonly) BOOL secondaryAudioShouldBeSilencedHint;
@property(readonly) NSUInteger recordPermission;
- (void)requestRecordPermission:(void (^)(BOOL granted))handler;
- (BOOL)setActive:(BOOL)active error:(NSError **)error;
- (BOOL)setActive:(BOOL)active withOptions:(NSUInteger)options error:(NSError **)error;
- (BOOL)setCategory:(NSString *)category error:(NSError **)error;
- (BOOL)setCategory:(NSString *)category withOptions:(NSUInteger)options error:(NSError **)error;
- (BOOL)setCategory:(NSString *)category mode:(NSString *)mode options:(NSUInteger)options error:(NSError **)error;
- (BOOL)setMode:(NSString *)mode error:(NSError **)error;
- (BOOL)setPreferredSampleRate:(double)rate error:(NSError **)error;
- (BOOL)setPreferredIOBufferDuration:(NSTimeInterval)duration error:(NSError **)error;
- (BOOL)setPreferredOutputNumberOfChannels:(NSInteger)count error:(NSError **)error;
- (BOOL)overrideOutputAudioPort:(NSUInteger)port error:(NSError **)error;
@end
