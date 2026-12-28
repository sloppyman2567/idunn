// CAMetalLayer: textures to draw into, which go to a window.
//
// To present one, the GPU copies it into a texture that the window can show, and the
// host gets that when the copy is done. If the window or the device cannot share
// textures, the copy goes into a buffer, and the host gets the bytes. A layer hands
// out no more textures while the window has not drawn the pictures before.
#include "QuartzCore.h"

struct mutex {
    long signature;
    char opaque[56];
};
struct condition {
    long signature;
    char opaque[40];
};
struct seconds {
    long seconds, nanoseconds;
};
int pthread_mutex_init(struct mutex *mutex, const void *attributes);
int pthread_mutex_lock(struct mutex *mutex);
int pthread_mutex_unlock(struct mutex *mutex);
int pthread_mutex_destroy(struct mutex *mutex);
int pthread_cond_init(struct condition *condition, const void *attributes);
int pthread_cond_timedwait_relative_np(struct condition *condition, struct mutex *mutex, const struct seconds *time);
int pthread_cond_signal(struct condition *condition);
int pthread_cond_destroy(struct condition *condition);

// Buffers for textures need rows of this many bytes, or a multiple.
enum { ROW = 256, MOST_DRAWABLES = 3 };
// One for each drawable, and those that the window shows, draws and is about to draw.
enum { MOST_SHARED = MOST_DRAWABLES + 4 };

// A texture that the window can show.
@interface IdunnShared : NSObject {
    @package
    id<IdunnSharedTexture> texture;
    BOOL is_taken; // by a drawable whose picture has not come to the window
}
@end
@implementation IdunnShared
@end

@interface IdunnDrawable : NSObject <CAMetalDrawable> {
    @package
    IdunnShared *shared; // where the picture goes, or nil for a buffer
    NSMutableArray *handlers;
    BOOL is_used;
}
@property(readwrite, retain) id<MTLTexture> texture;
@property(readwrite, retain) CAMetalLayer *layer;
@property(readwrite) NSUInteger drawableID;
@property(readwrite) double presentedTime;
@end

@interface CAMetalLayer () {
    @package
    struct mutex mutex;
    struct condition came_back;
    // The textures that wait for use, and how many there are at all.
    NSMutableArray *free_textures;
    NSMutableArray *shared_textures;
    BOOL cannot_share;
    NSUInteger count, generation, next_number;
    BOOL has_size;
    CGSize own_size;
    id<MTLCommandQueue> queue;
}
- (void)takeBack:(IdunnDrawable *)drawable;
- (IdunnShared *)takeSharedLike:(id<MTLTexture>)texture;
- (void)show:(IdunnDrawable *)drawable;
@end

// What a drawable leaves for the next one.
@interface IdunnTexture : NSObject {
    @package
    id<MTLTexture> texture;
    id<MTLBuffer> pixels;
    NSUInteger row_bytes, generation;
}
@end
@implementation IdunnTexture
@end

@implementation IdunnDrawable {
    @package
    IdunnTexture *kept;
}
- (void)dealloc {
    // A program can also throw it away.
    if (kept) [self.layer takeBack:self];
}
- (void)addPresentedHandler:(void (^)(id<MTLDrawable> drawable))handler {
    if (!handlers) handlers = [NSMutableArray array];
    [handlers addObject:[handler copy]];
}
- (void)idunnPresentWith:(id<MTLCommandBuffer>)commands {
    if (is_used) return;
    is_used = YES;
    id<MTLTexture> texture = self.texture;
    shared = [self.layer takeSharedLike:texture];
    if (!shared && !kept->pixels) {
        kept->row_bytes = (4 * texture.width + ROW - 1) & -(NSUInteger)ROW;
        kept->pixels = [texture.device newBufferWithLength:kept->row_bytes * texture.height options:MTLResourceStorageModeShared];
    }
    id<MTLBlitCommandEncoder> encoder = [commands blitCommandEncoder];
    if (shared) {
        [encoder copyFromTexture:texture toTexture:shared->texture];
    } else if (kept->pixels) {
        [encoder copyFromTexture:texture
                         sourceSlice:0
                         sourceLevel:0
                        sourceOrigin:(MTLOrigin){0, 0, 0}
                          sourceSize:(MTLSize){texture.width, texture.height, 1}
                            toBuffer:kept->pixels
                   destinationOffset:0
              destinationBytesPerRow:kept->row_bytes
            destinationBytesPerImage:kept->row_bytes * texture.height];
    }
    [encoder endEncoding];
    [commands addCompletedHandler:^(id<MTLCommandBuffer> buffer) { [self.layer show:self]; }];
}
// The program has committed its own commands before this.
- (void)present {
    id<MTLCommandBuffer> commands = [self.layer->queue commandBuffer];
    [self idunnPresentWith:commands];
    [commands commit];
}
- (void)presentAtTime:(double)seconds {
    [self present];
}
- (void)presentAfterMinimumDuration:(double)seconds {
    [self present];
}
@end

@implementation CAMetalLayer
- (instancetype)init {
    if ((self = [super init])) {
        pthread_mutex_init(&mutex, NULL);
        pthread_cond_init(&came_back, NULL);
        free_textures = [NSMutableArray array];
        shared_textures = [NSMutableArray array];
        _pixelFormat = MTLPixelFormatBGRA8Unorm;
        _framebufferOnly = YES;
        _maximumDrawableCount = MOST_DRAWABLES;
        _displaySyncEnabled = YES;
        _allowsNextDrawableTimeout = YES;
        self.opaque = YES;
    }
    return self;
}
- (void)dealloc {
    pthread_mutex_destroy(&mutex);
    pthread_cond_destroy(&came_back);
}
- (id<MTLDevice>)preferredDevice {
    return MTLCreateSystemDefaultDevice();
}
// Textures from before a change are not used again.
- (void)startOver {
    pthread_mutex_lock(&mutex);
    generation++;
    count = 0;
    [free_textures removeAllObjects];
    [shared_textures removeAllObjects];
    cannot_share = NO;
    pthread_mutex_unlock(&mutex);
}
- (void)setDevice:(id<MTLDevice>)device {
    if (_device == device) return;
    _device = device;
    queue = [device newCommandQueue];
    [self startOver];
}
- (void)setPixelFormat:(NSUInteger)format {
    if (format != MTLPixelFormatBGRA8Unorm && format != MTLPixelFormatBGRA8Unorm + 1) {
        [NSException raise:NSInvalidArgumentException format:@"Idunn's windows cannot show pixels of the format %lu", format];
    }
    if (_pixelFormat == format) return;
    _pixelFormat = format;
    [self startOver];
}
- (void)setFramebufferOnly:(BOOL)only {
    if (_framebufferOnly == only) return;
    _framebufferOnly = only;
    [self startOver];
}
- (void)setMaximumDrawableCount:(NSUInteger)most {
    if (most < 2 || most > MOST_DRAWABLES) [NSException raise:NSInvalidArgumentException format:@"a layer has two or three drawables"];
    _maximumDrawableCount = most;
}
// Follows the layer until the program sets it.
- (CGSize)drawableSize {
    if (has_size) return own_size;
    CGSize size = self.bounds.size;
    return CGSizeMake(size.width * self.contentsScale, size.height * self.contentsScale);
}
- (void)setDrawableSize:(CGSize)size {
    has_size = YES;
    own_size = size;
}

- (IdunnTexture *)newTextureOfWidth:(NSUInteger)width height:(NSUInteger)height {
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:_pixelFormat width:width height:height mipmapped:NO];
    descriptor.storageMode = MTLStorageModePrivate;
    descriptor.usage = MTLTextureUsageRenderTarget;
    if (!_framebufferOnly) descriptor.usage |= MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    IdunnTexture *new = [IdunnTexture new];
    new->texture = [_device newTextureWithDescriptor:descriptor];
    new->generation = generation;
    return new->texture ? new : nil;
}

// Nil if the picture has to go through a buffer.
- (IdunnShared *)takeSharedLike:(id<MTLTexture>)texture {
    enum idunn_shares shares = window_number && idunn_window_shares ? idunn_window_shares(window_number) : IDUNN_SHARES_NOTHING;
    if (shares == IDUNN_SHARES_NOTHING) return nil;
    IdunnShared *found = nil;
    pthread_mutex_lock(&mutex);
    for (NSUInteger i = shared_textures.count; i-- && !found;) {
        IdunnShared *one = shared_textures[i];
        if (one->texture.width != texture.width || one->texture.height != texture.height || one->texture.pixelFormat != texture.pixelFormat) {
            [shared_textures removeObjectAtIndex:i]; // who uses it still has it
        } else if (!one->is_taken && !one->texture.idunnIsShown) {
            found = one;
        }
    }
    if (!found && !cannot_share && shared_textures.count < MOST_SHARED) {
        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:texture.pixelFormat
                                                                                              width:texture.width
                                                                                             height:texture.height
                                                                                          mipmapped:NO];
        descriptor.storageMode = MTLStorageModePrivate;
        found = [IdunnShared new];
        found->texture = [(id<IdunnSharingDevice>)texture.device idunnNewSharedTextureWithDescriptor:descriptor
                                                                                        inMainMemory:shares == IDUNN_SHARES_MAIN_MEMORY];
        if (found->texture) {
            [shared_textures addObject:found];
        } else {
            found = nil;
            cannot_share = YES;
        }
    }
    if (found) found->is_taken = YES;
    pthread_mutex_unlock(&mutex);
    return found;
}

// Wait until the window has drawn enough of the pictures before.
- (BOOL)waitForWindow {
    if (!_displaySyncEnabled || !window_number || !idunn_wait_for_window) return YES;
    while (!idunn_wait_for_window(window_number)) {
        if (_allowsNextDrawableTimeout) return NO;
    }
    return YES;
}

- (id<CAMetalDrawable>)nextDrawable {
    CGSize size = self.drawableSize;
    if (!_device || size.width < 1 || size.height < 1 || ![self waitForWindow]) return nil;
    NSUInteger width = (NSUInteger)size.width, height = (NSUInteger)size.height;
    IdunnTexture *found = nil;
    pthread_mutex_lock(&mutex);
    while (!found) {
        found = free_textures.lastObject;
        if (found) {
            [free_textures removeLastObject];
            if (found->texture.width == width && found->texture.height == height) break;
            // It is from before a new size.
            found = nil;
            count--;
        } else if (count < _maximumDrawableCount) {
            found = [self newTextureOfWidth:width height:height];
            if (!found) break;
            count++;
        } else {
            struct seconds second = {1, 0};
            int error = pthread_cond_timedwait_relative_np(&came_back, &mutex, &second);
            if (error && _allowsNextDrawableTimeout && !free_textures.count) break;
        }
    }
    NSUInteger number = next_number++;
    pthread_mutex_unlock(&mutex);
    if (!found) return nil;
    IdunnDrawable *drawable = [IdunnDrawable new];
    drawable->kept = found;
    drawable.texture = found->texture;
    drawable.layer = self;
    drawable.drawableID = number;
    return drawable;
}
- (void)takeBack:(IdunnDrawable *)drawable {
    IdunnTexture *texture = drawable->kept;
    drawable->kept = nil;
    pthread_mutex_lock(&mutex);
    if (drawable->shared) drawable->shared->is_taken = NO;
    if (texture && texture->generation == generation) [free_textures addObject:texture];
    pthread_cond_signal(&came_back);
    pthread_mutex_unlock(&mutex);
}
- (void)show:(IdunnDrawable *)drawable {
    id<MTLTexture> texture = drawable.texture;
    IdunnShared *shared = drawable->shared;
    IdunnTexture *kept = drawable->kept;
    if (window_number && idunn_show_picture && (shared || kept->pixels)) {
        struct idunn_picture picture = {
            shared ? NULL : kept->pixels.contents, shared ? shared->texture.idunnHost : 0, texture.width, texture.height, kept->row_bytes, self.isOpaque,
        };
        idunn_show_picture(window_number, &picture);
    }
    // The host has a copy now, or knows that it uses the shared texture.
    [self takeBack:drawable];
    drawable.presentedTime = CACurrentMediaTime();
    for (void (^handler)(id<MTLDrawable>) in drawable->handlers) handler(drawable);
}
@end
