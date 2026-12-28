// AVAudioSession.
#include "AVFAudio.h"

#define NAME(name) NSString *const name = @ #name;
#include "Names.def"
#undef NAME

enum { BAD_PARAMETER = -50 };
enum { PERMISSION_DENIED = 'deny' };

@implementation AVAudioSessionChannelDescription
- (instancetype)initWithNumber:(NSUInteger)number ofPort:(NSString *)port {
    if ((self = [super init])) {
        _channelNumber = number;
        _channelLabel = (unsigned)number; // kAudioChannelLabel_Left and _Right
        _channelName = number == 1 ? @"Left" : @"Right";
        _owningPortUID = port;
    }
    return self;
}
@end
// The host does not say what its sound goes to, so it is always the speaker.
@implementation AVAudioSessionPortDescription
- (instancetype)init {
    if ((self = [super init])) {
        _portType = AVAudioSessionPortBuiltInSpeaker;
        _portName = _UID = @"Speaker";
        _channels = @[[[AVAudioSessionChannelDescription alloc] initWithNumber:1 ofPort:_UID],
                      [[AVAudioSessionChannelDescription alloc] initWithNumber:2 ofPort:_UID]];
    }
    return self;
}
@end
@implementation AVAudioSessionRouteDescription
- (instancetype)init {
    if ((self = [super init])) {
        _inputs = @[];
        _outputs = @[[AVAudioSessionPortDescription new]];
    }
    return self;
}
@end

@implementation AVAudioSession
+ (AVAudioSession *)sharedInstance {
    static AVAudioSession *session;
    @synchronized(self) {
        if (!session) session = [self new];
        return session;
    }
}
- (instancetype)init {
    if ((self = [super init])) {
        _category = AVAudioSessionCategorySoloAmbient;
        _mode = AVAudioSessionModeDefault;
        _sampleRate = _preferredSampleRate = 48000;
        _IOBufferDuration = _preferredIOBufferDuration = 1024 / 48000.0;
        _outputLatency = 0.02;
        _outputVolume = 1;
        _outputNumberOfChannels = _maximumOutputNumberOfChannels = 2;
        _recordPermission = PERMISSION_DENIED;
        _currentRoute = [AVAudioSessionRouteDescription new];
        _availableInputs = @[];
    }
    return self;
}
- (NSArray *)availableCategories {
    return @[AVAudioSessionCategoryAmbient, AVAudioSessionCategorySoloAmbient, AVAudioSessionCategoryPlayback,
             AVAudioSessionCategoryRecord, AVAudioSessionCategoryPlayAndRecord];
}
- (void)requestRecordPermission:(void (^)(BOOL granted))handler {
    [[NSRunLoop mainRunLoop] performBlock:^{ handler(NO); }];
}
- (BOOL)setActive:(BOOL)active error:(NSError **)error {
    return YES;
}
- (BOOL)setActive:(BOOL)active withOptions:(NSUInteger)options error:(NSError **)error {
    return YES;
}
- (BOOL)setCategory:(NSString *)category mode:(NSString *)mode options:(NSUInteger)options error:(NSError **)error {
    if (![self.availableCategories containsObject:category] || !mode) {
        if (error) *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:BAD_PARAMETER userInfo:nil];
        return NO;
    }
    @synchronized(self) {
        _category = [category copy];
        _mode = [mode copy];
        _categoryOptions = options;
    }
    return YES;
}
- (BOOL)setCategory:(NSString *)category error:(NSError **)error {
    return [self setCategory:category mode:AVAudioSessionModeDefault options:0 error:error];
}
- (BOOL)setCategory:(NSString *)category withOptions:(NSUInteger)options error:(NSError **)error {
    return [self setCategory:category mode:AVAudioSessionModeDefault options:options error:error];
}
- (BOOL)setMode:(NSString *)mode error:(NSError **)error {
    return [self setCategory:self.category mode:mode options:self.categoryOptions error:error];
}
// Queues have the rates that they are made with, whatever this says.
- (BOOL)setPreferredSampleRate:(double)rate error:(NSError **)error {
    _preferredSampleRate = rate;
    return YES;
}
- (BOOL)setPreferredIOBufferDuration:(NSTimeInterval)duration error:(NSError **)error {
    _preferredIOBufferDuration = duration;
    return YES;
}
- (BOOL)setPreferredOutputNumberOfChannels:(NSInteger)count error:(NSError **)error {
    return YES;
}
- (BOOL)overrideOutputAudioPort:(NSUInteger)port error:(NSError **)error {
    return YES;
}
@end
