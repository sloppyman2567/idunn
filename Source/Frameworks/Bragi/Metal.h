// Idunn's Metal: the part of Apple's interface that Bragi has, as ARM64 code in
// the guest. It is our own implementation of the public interface. Names and
// constants are those of Apple's documentation.
//
// Programs know the objects of a device only by their protocols, so our classes
// for them have names of our own. Programs create descriptors by class.
#pragma once

#include "../Foundation/Foundation.h"
#include "Structures.h"

typedef struct {
    NSUInteger width, height, depth;
} MTLSize;
typedef struct {
    NSUInteger x, y, z;
} MTLOrigin;
typedef struct {
    MTLOrigin origin;
    MTLSize size;
} MTLRegion;
typedef struct {
    double red, green, blue, alpha;
} MTLClearColor;
typedef struct {
    double originX, originY, width, height, znear, zfar;
} MTLViewport;
typedef struct {
    NSUInteger x, y, width, height;
} MTLScissorRect;
typedef struct {
    unsigned char red, green, blue, alpha;
} MTLTextureSwizzleChannels;

// Bragi hands most constants on without a look at them. Here are the ones that
// it uses itself.
enum { MTLPixelFormatInvalid = 0, MTLPixelFormatR32Uint = 53, MTLPixelFormatRGBA8Unorm = 70, MTLPixelFormatRGBA8Unorm_sRGB = 71, MTLPixelFormatBGRA8Unorm = 80,
       MTLPixelFormatASTC_6x6_sRGB = 190, MTLPixelFormatASTC_6x6_LDR = 208, MTLPixelFormatDepth32Float = 252 };
enum { MTLTextureType2D = 2, MTLTextureType2DArray = 3, MTLTextureTypeCube = 5, MTLTextureType3D = 7, MTLTextureTypeTextureBuffer = 9 };
enum { MTLTextureUsageShaderRead = 1, MTLTextureUsageShaderWrite = 2, MTLTextureUsageRenderTarget = 4 };
enum { MTLStorageModeShared, MTLStorageModeManaged, MTLStorageModePrivate, MTLStorageModeMemoryless };
enum { MTLResourceStorageModeShared = 0, MTLResourceStorageModeManaged = 1 << 4, MTLResourceStorageModePrivate = 2 << 4 };
enum { MTLLoadActionDontCare, MTLLoadActionLoad, MTLLoadActionClear };
enum { MTLStoreActionDontCare, MTLStoreActionStore, MTLStoreActionMultisampleResolve };
enum { MTLPrimitiveTypePoint, MTLPrimitiveTypeLine, MTLPrimitiveTypeLineStrip, MTLPrimitiveTypeTriangle, MTLPrimitiveTypeTriangleStrip };
enum { MTLBlendFactorZero, MTLBlendFactorOne, MTLBlendFactorSourceAlpha = 4, MTLBlendFactorOneMinusSourceAlpha = 5 };
enum { MTLColorWriteMaskAll = 15 };
enum { MTLCompareFunctionNever, MTLCompareFunctionLess, MTLCompareFunctionAlways = 7 };
enum { MTLSamplerAddressModeClampToEdge, MTLSamplerAddressModeRepeat = 2 };
enum { MTLSamplerMinMagFilterNearest, MTLSamplerMinMagFilterLinear };
enum { MTLVertexStepFunctionPerVertex = 1 };
enum { MTLVertexFormatUChar4Normalized = 9, MTLVertexFormatFloat2 = 29 };
enum { MTLDataTypeFloat = 3, MTLDataTypeUInt = 33, MTLDataTypeBool = 53 };
enum { MTLIndexTypeUInt16, MTLIndexTypeUInt32 };
enum { MTLHeapTypeAutomatic, MTLHeapTypePlacement, MTLHeapTypeSparse };
enum { MTLGPUFamilyApple1 = 1001, MTLGPUFamilyApple3 = 1003, MTLGPUFamilyCommon2 = 3002 };
enum { MTLFeatureSet_iOS_GPUFamily4_v1 = 11, MTLFeatureSet_iOS_GPUFamily3_v4 = 14 };
enum { MTLGPUFamilyMac1 = 2001, MTLGPUFamilyMac2 = 2002, MTLGPUFamilyCommon1 = 3001, MTLGPUFamilyCommon3 = 3003 };
enum { MTLFeatureSet_macOS_GPUFamily1_v1 = 10000, MTLFeatureSet_macOS_ReadWriteTextureTier2 = 10002, MTLFeatureSet_macOS_GPUFamily2_v1 = 10005 };
typedef enum : NSUInteger {
    MTLCommandBufferStatusNotEnqueued,
    MTLCommandBufferStatusEnqueued,
    MTLCommandBufferStatusCommitted,
    MTLCommandBufferStatusScheduled,
    MTLCommandBufferStatusCompleted,
    MTLCommandBufferStatusError
} MTLCommandBufferStatus;
enum { MTLLibraryErrorUnsupported = 1, MTLLibraryErrorInternal, MTLLibraryErrorCompileFailure, MTLLibraryErrorCompileWarning,
       MTLLibraryErrorFunctionNotFound, MTLLibraryErrorFileNotFound };

EXPORT extern NSString *const MTLLibraryErrorDomain;
EXPORT extern NSString *const MTLCommandBufferErrorDomain;

@class MTLTextureDescriptor, MTLSamplerDescriptor, MTLDepthStencilDescriptor, MTLRenderPipelineDescriptor, MTLComputePipelineDescriptor,
    MTLRenderPassDescriptor, MTLFunctionConstantValues, MTLCompileOptions;
@protocol MTLDevice, MTLCommandQueue, MTLCommandBuffer, MTLTexture, MTLDrawable, MTLHeap;

// ---- Resources ----

@protocol MTLResource <NSObject>
@property(copy) NSString *label;
@property(readonly) id<MTLDevice> device;
@property(readonly) NSUInteger cpuCacheMode;
@property(readonly) NSUInteger storageMode;
@property(readonly) NSUInteger hazardTrackingMode;
@property(readonly) NSUInteger resourceOptions;
@property(readonly) NSUInteger allocatedSize;
@property(readonly) id<MTLHeap> heap;
@property(readonly) NSUInteger heapOffset;
- (NSUInteger)setPurgeableState:(NSUInteger)state;
- (void)makeAliasable;
@property(readonly, getter=isAliasable) BOOL aliasable;
@end

@protocol MTLBuffer <MTLResource>
@property(readonly) NSUInteger length;
@property(readonly) uint64_t gpuAddress;
- (void *)contents;
- (void)didModifyRange:(NSRange)range;
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor offset:(NSUInteger)offset bytesPerRow:(NSUInteger)row_bytes;
- (void)addDebugMarker:(NSString *)marker range:(NSRange)range;
- (void)removeAllDebugMarkers;
@end

@protocol MTLTexture <MTLResource>
@property(readonly) NSUInteger textureType;
@property(readonly) NSUInteger pixelFormat;
@property(readonly) NSUInteger width;
@property(readonly) NSUInteger height;
@property(readonly) NSUInteger depth;
@property(readonly) NSUInteger mipmapLevelCount;
@property(readonly) NSUInteger sampleCount;
@property(readonly) NSUInteger arrayLength;
@property(readonly) NSUInteger usage;
@property(readonly) MTLTextureSwizzleChannels swizzle;
@property(readonly) BOOL allowGPUOptimizedContents;
@property(readonly, getter=isFramebufferOnly) BOOL framebufferOnly;
@property(readonly, getter=isShareable) BOOL shareable;
@property(readonly) id<MTLTexture> parentTexture;
@property(readonly) NSUInteger parentRelativeLevel;
@property(readonly) NSUInteger parentRelativeSlice;
@property(readonly) id<MTLBuffer> buffer;
@property(readonly) NSUInteger bufferOffset;
@property(readonly) NSUInteger bufferBytesPerRow;
@property(readonly) void *iosurface;
@property(readonly) NSUInteger iosurfacePlane;
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level withBytes:(const void *)bytes bytesPerRow:(NSUInteger)row_bytes;
- (void)replaceRegion:(MTLRegion)region
          mipmapLevel:(NSUInteger)level
                slice:(NSUInteger)slice
            withBytes:(const void *)bytes
          bytesPerRow:(NSUInteger)row_bytes
        bytesPerImage:(NSUInteger)image_bytes;
- (void)getBytes:(void *)bytes bytesPerRow:(NSUInteger)row_bytes fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level;
- (void)getBytes:(void *)bytes
     bytesPerRow:(NSUInteger)row_bytes
   bytesPerImage:(NSUInteger)image_bytes
      fromRegion:(MTLRegion)region
     mipmapLevel:(NSUInteger)level
           slice:(NSUInteger)slice;
- (id<MTLTexture>)newTextureViewWithPixelFormat:(NSUInteger)format;
- (id<MTLTexture>)newTextureViewWithPixelFormat:(NSUInteger)format textureType:(NSUInteger)type levels:(NSRange)levels slices:(NSRange)slices;
- (id<MTLTexture>)newTextureViewWithPixelFormat:(NSUInteger)format
                                    textureType:(NSUInteger)type
                                         levels:(NSRange)levels
                                         slices:(NSRange)slices
                                        swizzle:(MTLTextureSwizzleChannels)swizzle;
@end

// ---- Shaders and states ----

@protocol MTLFunction <NSObject>
@property(copy) NSString *label;
@property(readonly) id<MTLDevice> device;
@property(readonly) NSString *name;
@property(readonly) NSUInteger functionType;
@end

@protocol MTLLibrary <NSObject>
@property(copy) NSString *label;
@property(readonly) id<MTLDevice> device;
@property(readonly) NSArray *functionNames;
@property(readonly) NSUInteger type;
@property(readonly) NSString *installName;
- (id<MTLFunction>)newFunctionWithName:(NSString *)name;
- (id<MTLFunction>)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)values error:(NSError **)error;
- (void)newFunctionWithName:(NSString *)name
             constantValues:(MTLFunctionConstantValues *)values
          completionHandler:(void (^)(id<MTLFunction> function, NSError *error))handler;
@end

@protocol MTLRenderPipelineState <NSObject>
@property(readonly) NSString *label;
@property(readonly) id<MTLDevice> device;
@end

@protocol MTLComputePipelineState <NSObject>
@property(readonly) NSString *label;
@property(readonly) id<MTLDevice> device;
@property(readonly) NSUInteger maxTotalThreadsPerThreadgroup;
@property(readonly) NSUInteger threadExecutionWidth;
@property(readonly) NSUInteger staticThreadgroupMemoryLength;
@end

@protocol MTLSamplerState <NSObject>
@property(readonly) NSString *label;
@property(readonly) id<MTLDevice> device;
@end

@protocol MTLDepthStencilState <NSObject>
@property(readonly) NSString *label;
@property(readonly) id<MTLDevice> device;
@end

// ---- Commands ----

@protocol MTLCommandEncoder <NSObject>
@property(copy) NSString *label;
@property(readonly) id<MTLDevice> device;
- (void)endEncoding;
- (void)insertDebugSignpost:(NSString *)text;
- (void)pushDebugGroup:(NSString *)text;
- (void)popDebugGroup;
@end

@protocol MTLRenderCommandEncoder <MTLCommandEncoder>
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)state;
- (void)setVertexBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setVertexBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setVertexBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setVertexBuffers:(const __unsafe_unretained id<MTLBuffer>[])buffers offsets:(const NSUInteger[])offsets withRange:(NSRange)range;
- (void)setVertexTexture:(id<MTLTexture>)texture atIndex:(NSUInteger)index;
- (void)setVertexTextures:(const __unsafe_unretained id<MTLTexture>[])textures withRange:(NSRange)range;
- (void)setVertexSamplerState:(id<MTLSamplerState>)sampler atIndex:(NSUInteger)index;
- (void)setVertexSamplerState:(id<MTLSamplerState>)sampler lodMinClamp:(float)min lodMaxClamp:(float)max atIndex:(NSUInteger)index;
- (void)setVertexSamplerStates:(const __unsafe_unretained id<MTLSamplerState>[])samplers withRange:(NSRange)range;
- (void)setFragmentBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setFragmentBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setFragmentBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setFragmentBuffers:(const __unsafe_unretained id<MTLBuffer>[])buffers offsets:(const NSUInteger[])offsets withRange:(NSRange)range;
- (void)setFragmentTexture:(id<MTLTexture>)texture atIndex:(NSUInteger)index;
- (void)setFragmentTextures:(const __unsafe_unretained id<MTLTexture>[])textures withRange:(NSRange)range;
- (void)setFragmentSamplerState:(id<MTLSamplerState>)sampler atIndex:(NSUInteger)index;
- (void)setFragmentSamplerState:(id<MTLSamplerState>)sampler lodMinClamp:(float)min lodMaxClamp:(float)max atIndex:(NSUInteger)index;
- (void)setFragmentSamplerStates:(const __unsafe_unretained id<MTLSamplerState>[])samplers withRange:(NSRange)range;
- (void)setViewport:(MTLViewport)viewport;
- (void)setViewports:(const MTLViewport[])viewports count:(NSUInteger)count;
- (void)setScissorRect:(MTLScissorRect)rect;
- (void)setScissorRects:(const MTLScissorRect[])rects count:(NSUInteger)count;
- (void)setFrontFacingWinding:(NSUInteger)winding;
- (void)setCullMode:(NSUInteger)mode;
- (void)setDepthClipMode:(NSUInteger)mode;
- (void)setDepthBias:(float)bias slopeScale:(float)scale clamp:(float)clamp;
- (void)setDepthTestMinBound:(float)min maxBound:(float)max;
- (void)setTriangleFillMode:(NSUInteger)mode;
- (void)setBlendColorRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha;
- (void)setDepthStencilState:(id<MTLDepthStencilState>)state;
- (void)setStencilReferenceValue:(uint32_t)value;
- (void)setStencilFrontReferenceValue:(uint32_t)front backReferenceValue:(uint32_t)back;
- (void)setVisibilityResultMode:(NSUInteger)mode offset:(NSUInteger)offset;
- (void)setColorStoreAction:(NSUInteger)action atIndex:(NSUInteger)index;
- (void)setDepthStoreAction:(NSUInteger)action;
- (void)setStencilStoreAction:(NSUInteger)action;
- (void)drawPrimitives:(NSUInteger)type vertexStart:(NSUInteger)start vertexCount:(NSUInteger)count;
- (void)drawPrimitives:(NSUInteger)type vertexStart:(NSUInteger)start vertexCount:(NSUInteger)count instanceCount:(NSUInteger)instances;
- (void)drawPrimitives:(NSUInteger)type
           vertexStart:(NSUInteger)start
           vertexCount:(NSUInteger)count
         instanceCount:(NSUInteger)instances
          baseInstance:(NSUInteger)first;
- (void)drawPrimitives:(NSUInteger)type indirectBuffer:(id<MTLBuffer>)buffer indirectBufferOffset:(NSUInteger)offset;
- (void)drawIndexedPrimitives:(NSUInteger)type
                   indexCount:(NSUInteger)count
                    indexType:(NSUInteger)index_type
                  indexBuffer:(id<MTLBuffer>)indices
            indexBufferOffset:(NSUInteger)offset;
- (void)drawIndexedPrimitives:(NSUInteger)type
                   indexCount:(NSUInteger)count
                    indexType:(NSUInteger)index_type
                  indexBuffer:(id<MTLBuffer>)indices
            indexBufferOffset:(NSUInteger)offset
                instanceCount:(NSUInteger)instances;
- (void)drawIndexedPrimitives:(NSUInteger)type
                   indexCount:(NSUInteger)count
                    indexType:(NSUInteger)index_type
                  indexBuffer:(id<MTLBuffer>)indices
            indexBufferOffset:(NSUInteger)offset
                instanceCount:(NSUInteger)instances
                   baseVertex:(NSInteger)base
                 baseInstance:(NSUInteger)first;
- (void)drawIndexedPrimitives:(NSUInteger)type
                    indexType:(NSUInteger)index_type
                  indexBuffer:(id<MTLBuffer>)indices
            indexBufferOffset:(NSUInteger)offset
               indirectBuffer:(id<MTLBuffer>)buffer
         indirectBufferOffset:(NSUInteger)buffer_offset;
- (void)useResource:(id<MTLResource>)resource usage:(NSUInteger)usage;
- (void)useResource:(id<MTLResource>)resource usage:(NSUInteger)usage stages:(NSUInteger)stages;
- (void)useResources:(const __unsafe_unretained id<MTLResource>[])resources count:(NSUInteger)count usage:(NSUInteger)usage;
- (void)useResources:(const __unsafe_unretained id<MTLResource>[])resources count:(NSUInteger)count usage:(NSUInteger)usage stages:(NSUInteger)stages;
- (void)useHeap:(id<MTLHeap>)heap;
- (void)useHeaps:(const __unsafe_unretained id<MTLHeap>[])heaps count:(NSUInteger)count;
- (void)useHeap:(id<MTLHeap>)heap stages:(NSUInteger)stages;
- (void)useHeaps:(const __unsafe_unretained id<MTLHeap>[])heaps count:(NSUInteger)count stages:(NSUInteger)stages;
- (void)memoryBarrierWithScope:(NSUInteger)scope afterStages:(NSUInteger)after beforeStages:(NSUInteger)before;
@end

@protocol MTLComputeCommandEncoder <MTLCommandEncoder>
@property(readonly) NSUInteger dispatchType;
- (void)setComputePipelineState:(id<MTLComputePipelineState>)state;
- (void)setBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setBuffers:(const __unsafe_unretained id<MTLBuffer>[])buffers offsets:(const NSUInteger[])offsets withRange:(NSRange)range;
- (void)setTexture:(id<MTLTexture>)texture atIndex:(NSUInteger)index;
- (void)setTextures:(const __unsafe_unretained id<MTLTexture>[])textures withRange:(NSRange)range;
- (void)setSamplerState:(id<MTLSamplerState>)sampler atIndex:(NSUInteger)index;
- (void)setSamplerState:(id<MTLSamplerState>)sampler lodMinClamp:(float)min lodMaxClamp:(float)max atIndex:(NSUInteger)index;
- (void)setSamplerStates:(const __unsafe_unretained id<MTLSamplerState>[])samplers withRange:(NSRange)range;
- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)dispatchThreadgroups:(MTLSize)grid threadsPerThreadgroup:(MTLSize)group;
- (void)dispatchThreads:(MTLSize)grid threadsPerThreadgroup:(MTLSize)group;
- (void)dispatchThreadgroupsWithIndirectBuffer:(id<MTLBuffer>)buffer
                          indirectBufferOffset:(NSUInteger)offset
                         threadsPerThreadgroup:(MTLSize)group;
- (void)useResource:(id<MTLResource>)resource usage:(NSUInteger)usage;
- (void)useResources:(const __unsafe_unretained id<MTLResource>[])resources count:(NSUInteger)count usage:(NSUInteger)usage;
- (void)useHeap:(id<MTLHeap>)heap;
- (void)useHeaps:(const __unsafe_unretained id<MTLHeap>[])heaps count:(NSUInteger)count;
- (void)memoryBarrierWithScope:(NSUInteger)scope;
- (void)memoryBarrierWithResources:(const __unsafe_unretained id<MTLResource>[])resources count:(NSUInteger)count;
@end

@protocol MTLBlitCommandEncoder <MTLCommandEncoder>
- (void)copyFromBuffer:(id<MTLBuffer>)from
          sourceOffset:(NSUInteger)from_offset
              toBuffer:(id<MTLBuffer>)to
     destinationOffset:(NSUInteger)to_offset
                  size:(NSUInteger)size;
- (void)copyFromBuffer:(id<MTLBuffer>)from
          sourceOffset:(NSUInteger)offset
     sourceBytesPerRow:(NSUInteger)row_bytes
   sourceBytesPerImage:(NSUInteger)image_bytes
            sourceSize:(MTLSize)size
             toTexture:(id<MTLTexture>)to
      destinationSlice:(NSUInteger)slice
      destinationLevel:(NSUInteger)level
     destinationOrigin:(MTLOrigin)origin;
- (void)copyFromBuffer:(id<MTLBuffer>)from
          sourceOffset:(NSUInteger)offset
     sourceBytesPerRow:(NSUInteger)row_bytes
   sourceBytesPerImage:(NSUInteger)image_bytes
            sourceSize:(MTLSize)size
             toTexture:(id<MTLTexture>)to
      destinationSlice:(NSUInteger)slice
      destinationLevel:(NSUInteger)level
     destinationOrigin:(MTLOrigin)origin
               options:(NSUInteger)options;
- (void)copyFromTexture:(id<MTLTexture>)from
                 sourceSlice:(NSUInteger)slice
                 sourceLevel:(NSUInteger)level
                sourceOrigin:(MTLOrigin)origin
                  sourceSize:(MTLSize)size
                    toBuffer:(id<MTLBuffer>)to
           destinationOffset:(NSUInteger)offset
      destinationBytesPerRow:(NSUInteger)row_bytes
    destinationBytesPerImage:(NSUInteger)image_bytes;
- (void)copyFromTexture:(id<MTLTexture>)from
                 sourceSlice:(NSUInteger)slice
                 sourceLevel:(NSUInteger)level
                sourceOrigin:(MTLOrigin)origin
                  sourceSize:(MTLSize)size
                    toBuffer:(id<MTLBuffer>)to
           destinationOffset:(NSUInteger)offset
      destinationBytesPerRow:(NSUInteger)row_bytes
    destinationBytesPerImage:(NSUInteger)image_bytes
                     options:(NSUInteger)options;
- (void)copyFromTexture:(id<MTLTexture>)from
            sourceSlice:(NSUInteger)from_slice
            sourceLevel:(NSUInteger)from_level
           sourceOrigin:(MTLOrigin)from_origin
             sourceSize:(MTLSize)size
              toTexture:(id<MTLTexture>)to
       destinationSlice:(NSUInteger)to_slice
       destinationLevel:(NSUInteger)to_level
      destinationOrigin:(MTLOrigin)to_origin;
- (void)copyFromTexture:(id<MTLTexture>)from
            sourceSlice:(NSUInteger)from_slice
            sourceLevel:(NSUInteger)from_level
              toTexture:(id<MTLTexture>)to
       destinationSlice:(NSUInteger)to_slice
       destinationLevel:(NSUInteger)to_level
             sliceCount:(NSUInteger)slices
             levelCount:(NSUInteger)levels;
- (void)copyFromTexture:(id<MTLTexture>)from toTexture:(id<MTLTexture>)to;
- (void)fillBuffer:(id<MTLBuffer>)buffer range:(NSRange)range value:(uint8_t)value;
- (void)generateMipmapsForTexture:(id<MTLTexture>)texture;
- (void)synchronizeResource:(id<MTLResource>)resource;
- (void)synchronizeTexture:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level;
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture;
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level;
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture;
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level;
@end

// For QuartzCore: a texture that a window can show without a copy, or nil. The program may
// draw into it again when it is not shown any more.
@protocol IdunnSharedTexture <MTLTexture>
- (word)idunnHost;
- (BOOL)idunnIsShown;
@end
@protocol IdunnSharingDevice <MTLDevice>
- (id<IdunnSharedTexture>)idunnNewSharedTextureWithDescriptor:(MTLTextureDescriptor *)descriptor inMainMemory:(BOOL)is_in_main_memory;
@end

// A picture for a window. QuartzCore has the only class.
@protocol MTLDrawable <NSObject>
@property(readonly) NSUInteger drawableID;
@property(readonly) double presentedTime;
- (void)present;
- (void)presentAtTime:(double)seconds;
- (void)presentAfterMinimumDuration:(double)seconds;
- (void)addPresentedHandler:(void (^)(id<MTLDrawable> drawable))handler;
// Add what it takes to a command buffer that is not committed yet.
- (void)idunnPresentWith:(id<MTLCommandBuffer>)commands;
@end

typedef void (^MTLCommandBufferHandler)(id<MTLCommandBuffer> buffer);

@protocol MTLCommandBuffer <NSObject>
@property(copy) NSString *label;
@property(readonly) id<MTLDevice> device;
@property(readonly) id<MTLCommandQueue> commandQueue;
@property(readonly) BOOL retainedReferences;
@property(readonly) MTLCommandBufferStatus status;
@property(readonly) NSError *error;
- (void)enqueue;
- (void)commit;
- (void)presentDrawable:(id<MTLDrawable>)drawable;
- (void)presentDrawable:(id<MTLDrawable>)drawable atTime:(double)seconds;
- (void)presentDrawable:(id<MTLDrawable>)drawable afterMinimumDuration:(double)seconds;
- (void)addScheduledHandler:(MTLCommandBufferHandler)handler;
- (void)addCompletedHandler:(MTLCommandBufferHandler)handler;
- (void)waitUntilScheduled;
- (void)waitUntilCompleted;
- (id<MTLRenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)descriptor;
- (id<MTLComputeCommandEncoder>)computeCommandEncoder;
- (id<MTLComputeCommandEncoder>)computeCommandEncoderWithDispatchType:(NSUInteger)type;
- (id<MTLBlitCommandEncoder>)blitCommandEncoder;
- (void)pushDebugGroup:(NSString *)text;
- (void)popDebugGroup;
@end

@protocol MTLCommandQueue <NSObject>
@property(copy) NSString *label;
@property(readonly) id<MTLDevice> device;
- (id<MTLCommandBuffer>)commandBuffer;
- (id<MTLCommandBuffer>)commandBufferWithUnretainedReferences;
- (id<MTLCommandBuffer>)commandBufferWithDescriptor:(id)descriptor;
- (void)insertDebugCaptureBoundary;
@end

// ---- Devices ----

typedef struct {
    NSUInteger size, align;
} MTLSizeAndAlign;

EXPORT @interface MTLHeapDescriptor : NSObject <NSCopying> {
    @package
    struct bragi_heap values;
}
@property NSUInteger size;
@property NSUInteger type;
@property NSUInteger resourceOptions;
@property NSUInteger cpuCacheMode;
@property NSUInteger storageMode;
@property NSUInteger hazardTrackingMode;
@end

@protocol MTLHeap <NSObject>
@property(copy) NSString *label;
@property(readonly) id<MTLDevice> device;
@property(readonly) NSUInteger type;
@property(readonly) NSUInteger resourceOptions;
@property(readonly) NSUInteger cpuCacheMode;
@property(readonly) NSUInteger storageMode;
@property(readonly) NSUInteger hazardTrackingMode;
@property(readonly) NSUInteger size;
@property(readonly) NSUInteger usedSize;
@property(readonly) NSUInteger currentAllocatedSize;
- (NSUInteger)maxAvailableSizeWithAlignment:(NSUInteger)alignment;
- (NSUInteger)setPurgeableState:(NSUInteger)state;
- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options;
- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options offset:(NSUInteger)offset;
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor;
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor offset:(NSUInteger)offset;
@end

@protocol MTLDevice <NSObject>
@property(readonly) NSString *name;
@property(readonly) uint64_t registryID;
@property(readonly) MTLSize maxThreadsPerThreadgroup;
@property(readonly) NSUInteger maxThreadgroupMemoryLength;
@property(readonly) NSUInteger maxBufferLength;
@property(readonly) uint64_t recommendedMaxWorkingSetSize;
@property(readonly) NSUInteger currentAllocatedSize;
@property(readonly) BOOL hasUnifiedMemory;
@property(readonly, getter=isLowPower) BOOL lowPower;
@property(readonly, getter=isHeadless) BOOL headless;
@property(readonly, getter=isRemovable) BOOL removable;
@property(readonly, getter=isDepth24Stencil8PixelFormatSupported) BOOL depth24Stencil8PixelFormatSupported;
@property(readonly) NSUInteger readWriteTextureSupport;
@property(readonly) NSUInteger argumentBuffersSupport;
- (BOOL)supportsFamily:(NSInteger)family;
- (BOOL)supportsFeatureSet:(NSUInteger)set;
- (BOOL)supportsTextureSampleCount:(NSUInteger)count;
- (NSUInteger)minimumLinearTextureAlignmentForPixelFormat:(NSUInteger)format;
- (NSUInteger)minimumTextureBufferAlignmentForPixelFormat:(NSUInteger)format;
- (id<MTLCommandQueue>)newCommandQueue;
- (id<MTLCommandQueue>)newCommandQueueWithMaxCommandBufferCount:(NSUInteger)count;
- (id<MTLCommandQueue>)newCommandQueueWithDescriptor:(id)descriptor;
- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options;
- (id<MTLBuffer>)newBufferWithBytes:(const void *)bytes length:(NSUInteger)length options:(NSUInteger)options;
- (id<MTLBuffer>)newBufferWithBytesNoCopy:(void *)bytes
                                   length:(NSUInteger)length
                                  options:(NSUInteger)options
                              deallocator:(void (^)(void *bytes, NSUInteger length))deallocator;
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor;
- (id<MTLHeap>)newHeapWithDescriptor:(MTLHeapDescriptor *)descriptor;
- (MTLSizeAndAlign)heapBufferSizeAndAlignWithLength:(NSUInteger)length options:(NSUInteger)options;
- (MTLSizeAndAlign)heapTextureSizeAndAlignWithDescriptor:(MTLTextureDescriptor *)descriptor;
- (id<MTLSamplerState>)newSamplerStateWithDescriptor:(MTLSamplerDescriptor *)descriptor;
- (id<MTLDepthStencilState>)newDepthStencilStateWithDescriptor:(MTLDepthStencilDescriptor *)descriptor;
- (id<MTLLibrary>)newDefaultLibrary;
- (id<MTLLibrary>)newLibraryWithFile:(NSString *)path error:(NSError **)error;
- (id<MTLLibrary>)newLibraryWithURL:(NSURL *)url error:(NSError **)error;
- (id<MTLLibrary>)newLibraryWithData:(id)data error:(NSError **)error;
- (id<MTLLibrary>)newLibraryWithSource:(NSString *)source options:(MTLCompileOptions *)options error:(NSError **)error;
- (void)newLibraryWithSource:(NSString *)source
                     options:(MTLCompileOptions *)options
           completionHandler:(void (^)(id<MTLLibrary> library, NSError *error))handler;
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor error:(NSError **)error;
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
                                                           options:(NSUInteger)options
                                                        reflection:(id *)reflection
                                                             error:(NSError **)error;
- (void)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
                           completionHandler:(void (^)(id<MTLRenderPipelineState> state, NSError *error))handler;
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)function error:(NSError **)error;
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)function
                                                           options:(NSUInteger)options
                                                        reflection:(id *)reflection
                                                             error:(NSError **)error;
- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)descriptor
                                                             options:(NSUInteger)options
                                                          reflection:(id *)reflection
                                                               error:(NSError **)error;
- (void)newComputePipelineStateWithFunction:(id<MTLFunction>)function
                          completionHandler:(void (^)(id<MTLComputePipelineState> state, NSError *error))handler;
@end

EXPORT id<MTLDevice> MTLCreateSystemDefaultDevice(void) __attribute__((ns_returns_retained));
EXPORT NSArray *MTLCopyAllDevices(void) __attribute__((ns_returns_retained));
EXPORT NSArray *MTLCopyAllDevicesWithObserver(id __strong *observer, void (^handler)(id<MTLDevice> device, NSString *change))
    __attribute__((ns_returns_retained));
EXPORT void MTLRemoveDeviceObserver(id observer);

// ---- Descriptors ----

// A fixed number of descriptors, which are there as soon as a program asks for
// one.
@interface BragiDescriptors : NSObject {
    @package
    id items[BRAGI_VERTEX_SLOTS];
}
- (id)objectAtIndexedSubscript:(NSUInteger)index;
- (void)setObject:(id)object atIndexedSubscript:(NSUInteger)index;
@end
#define DESCRIPTORS(name)                                                                                              \
    EXPORT @interface name##Array : BragiDescriptors                                                                   \
    -(name *)objectAtIndexedSubscript : (NSUInteger)index;                                                             \
    @end

EXPORT @interface MTLTextureDescriptor : NSObject <NSCopying> {
    @package
    struct bragi_texture values;
}
@property NSUInteger textureType;
@property NSUInteger pixelFormat;
@property NSUInteger width;
@property NSUInteger height;
@property NSUInteger depth;
@property NSUInteger mipmapLevelCount;
@property NSUInteger sampleCount;
@property NSUInteger arrayLength;
@property NSUInteger resourceOptions;
@property NSUInteger cpuCacheMode;
@property NSUInteger storageMode;
@property NSUInteger hazardTrackingMode;
@property NSUInteger usage;
@property BOOL allowGPUOptimizedContents;
@property MTLTextureSwizzleChannels swizzle;
+ (MTLTextureDescriptor *)texture2DDescriptorWithPixelFormat:(NSUInteger)format
                                                       width:(NSUInteger)width
                                                      height:(NSUInteger)height
                                                   mipmapped:(BOOL)mipmapped;
+ (MTLTextureDescriptor *)textureCubeDescriptorWithPixelFormat:(NSUInteger)format size:(NSUInteger)size mipmapped:(BOOL)mipmapped;
+ (MTLTextureDescriptor *)textureBufferDescriptorWithPixelFormat:(NSUInteger)format
                                                           width:(NSUInteger)width
                                                 resourceOptions:(NSUInteger)options
                                                           usage:(NSUInteger)usage;
@end

EXPORT @interface MTLSamplerDescriptor : NSObject <NSCopying> {
    @package
    struct bragi_sampler values;
}
@property NSUInteger minFilter;
@property NSUInteger magFilter;
@property NSUInteger mipFilter;
@property NSUInteger sAddressMode;
@property NSUInteger tAddressMode;
@property NSUInteger rAddressMode;
@property NSUInteger borderColor;
@property NSUInteger compareFunction;
@property NSUInteger maxAnisotropy;
@property BOOL normalizedCoordinates;
@property float lodMinClamp;
@property float lodMaxClamp;
@property BOOL lodAverage;
@property BOOL supportArgumentBuffers;
@property(copy) NSString *label;
@end

EXPORT @interface MTLStencilDescriptor : NSObject <NSCopying> {
    @package
    struct bragi_stencil values;
}
@property NSUInteger stencilCompareFunction;
@property NSUInteger stencilFailureOperation;
@property NSUInteger depthFailureOperation;
@property NSUInteger depthStencilPassOperation;
@property uint32_t readMask;
@property uint32_t writeMask;
@end
EXPORT @interface MTLDepthStencilDescriptor : NSObject <NSCopying>
@property NSUInteger depthCompareFunction;
@property(getter=isDepthWriteEnabled) BOOL depthWriteEnabled;
@property(copy) MTLStencilDescriptor *frontFaceStencil;
@property(copy) MTLStencilDescriptor *backFaceStencil;
@property(copy) NSString *label;
@end

EXPORT @interface MTLVertexAttributeDescriptor : NSObject <NSCopying> {
    @package
    struct bragi_attribute values;
}
@property NSUInteger format;
@property NSUInteger offset;
@property NSUInteger bufferIndex;
@end
EXPORT @interface MTLVertexBufferLayoutDescriptor : NSObject <NSCopying> {
    @package
    struct bragi_layout values;
}
@property NSUInteger stride;
@property NSUInteger stepFunction;
@property NSUInteger stepRate;
@end
DESCRIPTORS(MTLVertexAttributeDescriptor)
DESCRIPTORS(MTLVertexBufferLayoutDescriptor)
EXPORT @interface MTLVertexDescriptor : NSObject <NSCopying>
@property(readonly) MTLVertexAttributeDescriptorArray *attributes;
@property(readonly) MTLVertexBufferLayoutDescriptorArray *layouts;
+ (MTLVertexDescriptor *)vertexDescriptor;
- (void)reset;
@end

EXPORT @interface MTLPipelineBufferDescriptor : NSObject <NSCopying>
@property NSUInteger mutability;
@end
DESCRIPTORS(MTLPipelineBufferDescriptor)

EXPORT @interface MTLRenderPipelineColorAttachmentDescriptor : NSObject <NSCopying> {
    @package
    struct bragi_blend values;
}
@property NSUInteger pixelFormat;
@property NSUInteger writeMask;
@property(getter=isBlendingEnabled) BOOL blendingEnabled;
@property NSUInteger sourceRGBBlendFactor;
@property NSUInteger destinationRGBBlendFactor;
@property NSUInteger rgbBlendOperation;
@property NSUInteger sourceAlphaBlendFactor;
@property NSUInteger destinationAlphaBlendFactor;
@property NSUInteger alphaBlendOperation;
@end
DESCRIPTORS(MTLRenderPipelineColorAttachmentDescriptor)
EXPORT @interface MTLRenderPipelineDescriptor : NSObject <NSCopying> {
    @package
    struct bragi_render_pipeline values;
}
@property(copy) NSString *label;
@property(strong) id<MTLFunction> vertexFunction;
@property(strong) id<MTLFunction> fragmentFunction;
@property(copy) MTLVertexDescriptor *vertexDescriptor;
@property(readonly) MTLRenderPipelineColorAttachmentDescriptorArray *colorAttachments;
@property(readonly) MTLPipelineBufferDescriptorArray *vertexBuffers;
@property(readonly) MTLPipelineBufferDescriptorArray *fragmentBuffers;
@property NSUInteger depthAttachmentPixelFormat;
@property NSUInteger stencilAttachmentPixelFormat;
@property NSUInteger sampleCount;
@property NSUInteger rasterSampleCount;
@property NSUInteger inputPrimitiveTopology;
@property(getter=isAlphaToCoverageEnabled) BOOL alphaToCoverageEnabled;
@property(getter=isAlphaToOneEnabled) BOOL alphaToOneEnabled;
@property(getter=isRasterizationEnabled) BOOL rasterizationEnabled;
@property BOOL supportIndirectCommandBuffers;
@property(copy) NSArray *binaryArchives;
- (void)reset;
@end

EXPORT @interface MTLComputePipelineDescriptor : NSObject <NSCopying>
@property(copy) NSString *label;
@property(strong) id<MTLFunction> computeFunction;
@property BOOL threadGroupSizeIsMultipleOfThreadExecutionWidth;
@property NSUInteger maxTotalThreadsPerThreadgroup;
@property(readonly) MTLPipelineBufferDescriptorArray *buffers;
@property BOOL supportIndirectCommandBuffers;
@property(copy) NSArray *binaryArchives;
- (void)reset;
@end

EXPORT @interface MTLRenderPassAttachmentDescriptor : NSObject <NSCopying> {
    @package
    struct bragi_attachment values;
}
@property(strong) id<MTLTexture> texture;
@property NSUInteger level;
@property NSUInteger slice;
@property NSUInteger depthPlane;
@property(strong) id<MTLTexture> resolveTexture;
@property NSUInteger resolveLevel;
@property NSUInteger resolveSlice;
@property NSUInteger resolveDepthPlane;
@property NSUInteger loadAction;
@property NSUInteger storeAction;
@property NSUInteger storeActionOptions;
@end
EXPORT @interface MTLRenderPassColorAttachmentDescriptor : MTLRenderPassAttachmentDescriptor
@property MTLClearColor clearColor;
@end
EXPORT @interface MTLRenderPassDepthAttachmentDescriptor : MTLRenderPassAttachmentDescriptor
@property double clearDepth;
@property NSUInteger depthResolveFilter;
@end
EXPORT @interface MTLRenderPassStencilAttachmentDescriptor : MTLRenderPassAttachmentDescriptor
@property uint32_t clearStencil;
@property NSUInteger stencilResolveFilter;
@end
DESCRIPTORS(MTLRenderPassColorAttachmentDescriptor)
EXPORT @interface MTLRenderPassDescriptor : NSObject <NSCopying>
@property(readonly) MTLRenderPassColorAttachmentDescriptorArray *colorAttachments;
@property(copy) MTLRenderPassDepthAttachmentDescriptor *depthAttachment;
@property(copy) MTLRenderPassStencilAttachmentDescriptor *stencilAttachment;
@property(strong) id<MTLBuffer> visibilityResultBuffer;
@property NSUInteger renderTargetArrayLength;
@property NSUInteger renderTargetWidth;
@property NSUInteger renderTargetHeight;
@property NSUInteger defaultRasterSampleCount;
+ (MTLRenderPassDescriptor *)renderPassDescriptor;
@end

EXPORT @interface MTLFunctionConstantValues : NSObject <NSCopying> {
    @package
    struct bragi_constant *values;
    NSUInteger count, room;
}
- (void)setConstantValue:(const void *)value type:(NSUInteger)type atIndex:(NSUInteger)index;
- (void)setConstantValues:(const void *)values type:(NSUInteger)type withRange:(NSRange)range;
- (void)setConstantValue:(const void *)value type:(NSUInteger)type withName:(NSString *)name;
- (void)reset;
@end

EXPORT @interface MTLCompileOptions : NSObject <NSCopying>
@property(copy) NSDictionary *preprocessorMacros;
@property BOOL fastMathEnabled;
@property NSUInteger languageVersion;
@property NSUInteger libraryType;
@property(copy) NSString *installName;
@property(copy) NSArray *libraries;
@property BOOL preserveInvariance;
@end
