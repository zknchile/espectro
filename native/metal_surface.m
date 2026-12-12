#import <AppKit/AppKit.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <Metal/Metal.h>
#import "brain_renderer.h"
#import "forest_renderer.h"

typedef struct {
    float radius;
    float intensity;
} Ripple;

typedef struct {
    float travel;
    float time;
    float bass;
    float treble;
    float pulse;
    float displacement;
    Ripple ripples[5];
} VisualParameters;

_Static_assert(sizeof(VisualParameters) == 64, "VisualParameters must match Rust and Metal");

typedef struct {
    float origin[2], size[2], deviceSize[2];
    float deviceScale, padding;
    float levels[32], peaks[32];
} BarsParameters;

_Static_assert(sizeof(BarsParameters) == 288, "BarsParameters must match Rust and Metal");

typedef struct {
    const void *bytes;
    size_t length;
    const VisualParameters *reuseKey;
} ComputeParameters;

static id<MTLTexture> create_apple_mask(id<MTLDevice> device) {
    NSImage *apple = [NSImage imageWithSystemSymbolName:@"apple.logo" accessibilityDescription:nil];
    NSImageSymbolConfiguration *configuration =
        [NSImageSymbolConfiguration configurationWithPointSize:480 weight:NSFontWeightRegular];
    apple = [apple imageWithSymbolConfiguration:configuration];
    CGImageRef image = [apple CGImageForProposedRect:NULL context:nil hints:nil];
    if (!image) return nil;

    const size_t side = 512;
    uint8_t *alpha = calloc(side, side);
    if (!alpha) return nil;
    CGContextRef context = CGBitmapContextCreate(alpha, side, side, 8, side, NULL, kCGImageAlphaOnly);
    id<MTLTexture> texture = nil;
    if (context) {
        CGFloat width = CGImageGetWidth(image);
        CGFloat height = CGImageGetHeight(image);
        CGFloat scale = (side - 16.0) / MAX(width, height);
        CGRect rect = CGRectMake((side - width * scale) * 0.5, (side - height * scale) * 0.5,
                                 width * scale, height * scale);
        CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
        CGContextDrawImage(context, rect, image);

        MTLTextureDescriptor *descriptor =
            [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm
                                                               width:side height:side mipmapped:NO];
        descriptor.storageMode = MTLStorageModeShared;
        descriptor.usage = MTLTextureUsageShaderRead;
        texture = [device newTextureWithDescriptor:descriptor];
        [texture replaceRegion:MTLRegionMake2D(0, 0, side, side)
                   mipmapLevel:0 withBytes:alpha bytesPerRow:side];
        CGContextRelease(context);
    }
    free(alpha);
    return texture;
}

static id<MTLTexture> create_image_texture(id<MTLDevice> device, NSData *data) {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return nil;
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    CFRelease(source);
    if (!image) return nil;

    size_t width = CGImageGetWidth(image);
    size_t height = CGImageGetHeight(image);
    CGColorSpaceRef color = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width * 4, color,
        kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(color);
    id<MTLTexture> texture = nil;
    if (context) {
        CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
        MTLTextureDescriptor *descriptor =
            [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                               width:width height:height mipmapped:NO];
        descriptor.storageMode = MTLStorageModeShared;
        descriptor.usage = MTLTextureUsageShaderRead;
        texture = [device newTextureWithDescriptor:descriptor];
        [texture replaceRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0
                     withBytes:CGBitmapContextGetData(context) bytesPerRow:CGBitmapContextGetBytesPerRow(context)];
        CGContextRelease(context);
    }
    CGImageRelease(image);
    return texture;
}

typedef id (^RendererFactory)(id<MTLDevice> device, id<MTLLibrary> library, NSError **error);
typedef id<MTLTexture> (^PrepareImage)(id<MTLCommandBuffer> command, size_t width, size_t height);

@interface EspectroMetalSurface : NSObject {
    id<MTLCommandQueue> _queue;
    id<MTLComputePipelineState> _pipeline;
    id<MTLTexture> _inputTexture;
    id _renderer;
    CVMetalTextureCacheRef _cache;
    CVPixelBufferPoolRef _pool;
    size_t _width;
    size_t _height;

    // These fields are shared with the Metal completion handler.
    BOOL _rendering;
    BOOL _failed;
    CVPixelBufferRef _latest;
    BOOL _latestHasKey;
    VisualParameters _latestKey;
}
- (instancetype)initWithSource:(NSString *)source kernelName:(NSString *)kernelName
                   appleTribute:(bool)appleTribute imageData:(NSData *)imageData
              rendererFactory:(RendererFactory)rendererFactory
                          error:(NSError **)error;
- (CVPixelBufferRef)copyFrameWithWidth:(size_t)width
                               height:(size_t)height
                           parameters:(ComputeParameters)parameters
                          prepareImage:(PrepareImage)prepareImage
                               failed:(bool *)failed CF_RETURNS_RETAINED;
- (CVPixelBufferRef)copyBrainWithWidth:(size_t)width height:(size_t)height
                                frame:(const BrainFrame *)frame impulses:(const BrainImpulse *)impulses
                                count:(size_t)impulseCount failed:(bool *)failed CF_RETURNS_RETAINED;
- (CVPixelBufferRef)copyForestWithWidth:(size_t)width height:(size_t)height
                                 frame:(const ForestFrame *)frame runs:(const ForestRun *)runs
                         instanceCount:(uint32_t)instanceCount
                               failed:(bool *)failed CF_RETURNS_RETAINED;
@end

@implementation EspectroMetalSurface

- (instancetype)initWithSource:(NSString *)source kernelName:(NSString *)kernelName
                   appleTribute:(bool)appleTribute imageData:(NSData *)imageData
              rendererFactory:(RendererFactory)rendererFactory
                          error:(NSError **)error {
    self = [super init];
    if (!self) return nil;

    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    _queue = [device newCommandQueue];
    id<MTLLibrary> library = [device newLibraryWithSource:source options:nil error:error];
    id<MTLFunction> function = [library newFunctionWithName:kernelName];
    if (!_queue || !function) return nil;
    _pipeline = [device newComputePipelineStateWithFunction:function error:error];
    if (!_pipeline || CVMetalTextureCacheCreate(NULL, NULL, device, NULL, &_cache) != kCVReturnSuccess) {
        return nil;
    }
    if (rendererFactory) {
        _renderer = rendererFactory(device, library, error);
        if (!_renderer) return nil;
    }
    if (imageData) {
        _inputTexture = create_image_texture(device, imageData);
    } else if (appleTribute) {
        _inputTexture = create_apple_mask(device);
    }
    if ((imageData || appleTribute) && !_inputTexture) return nil;
    return self;
}

- (void)dealloc {
    if (_latest) CVPixelBufferRelease(_latest);
    if (_pool) CVPixelBufferPoolRelease(_pool);
    if (_cache) CFRelease(_cache);
}

- (BOOL)preparePoolWithWidth:(size_t)width height:(size_t)height {
    if (_pool && _width == width && _height == height) return YES;
    if (_pool) CVPixelBufferPoolRelease(_pool);
    _pool = NULL;
    NSDictionary *attributes = @{
        (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
        (__bridge NSString *)kCVPixelBufferWidthKey: @(width),
        (__bridge NSString *)kCVPixelBufferHeightKey: @(height),
        (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{},
        (__bridge NSString *)kCVPixelBufferMetalCompatibilityKey: @YES
    };
    _width = width;
    _height = height;
    return CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)attributes, &_pool) == kCVReturnSuccess;
}

- (BOOL)submitWithWidth:(size_t)width height:(size_t)height
              parameters:(ComputeParameters)parameters prepareImage:(PrepareImage)prepareImage {
    if (![self preparePoolWithWidth:width height:height]) return NO;

    NSDictionary *allocation = @{(__bridge NSString *)kCVPixelBufferPoolAllocationThresholdKey: @6};
    CVPixelBufferRef frame = NULL;
    CVReturn result = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
        NULL, _pool, (__bridge CFDictionaryRef)allocation, &frame
    );
    if (result == kCVReturnWouldExceedAllocationThreshold) {
        // GPUI still owns the buffers. Reuse the most recent frame this tick.
        _rendering = NO;
        return YES;
    }
    if (result != kCVReturnSuccess) return NO;

    NSDictionary *textureAttributes = @{
        (__bridge NSString *)kCVMetalTextureUsage: @(MTLTextureUsageShaderWrite)
    };
    CFDictionaryRef usage = (__bridge CFDictionaryRef)textureAttributes;
    CVMetalTextureRef y = NULL;
    CVMetalTextureRef uv = NULL;
    result = CVMetalTextureCacheCreateTextureFromImage(
        NULL, _cache, frame, usage, MTLPixelFormatR8Unorm, width, height, 0, &y
    );
    if (result == kCVReturnSuccess) {
        result = CVMetalTextureCacheCreateTextureFromImage(
            NULL, _cache, frame, usage, MTLPixelFormatRG8Unorm, width / 2, height / 2, 1, &uv
        );
    }
    id<MTLCommandBuffer> command = [_queue commandBuffer];
    id<MTLTexture> input = _inputTexture;
    if (result == kCVReturnSuccess && prepareImage) {
        input = prepareImage(command, width / 2, height / 2);
        if (!input) result = kCVReturnError;
    }
    id<MTLComputeCommandEncoder> encoder = result == kCVReturnSuccess ? [command computeCommandEncoder] : nil;
    if (!encoder) {
        if (uv) CFRelease(uv);
        if (y) CFRelease(y);
        CVPixelBufferRelease(frame);
        return NO;
    }

    [encoder setComputePipelineState:_pipeline];
    [encoder setTexture:CVMetalTextureGetTexture(y) atIndex:0];
    [encoder setTexture:CVMetalTextureGetTexture(uv) atIndex:1];
    if (input) [encoder setTexture:input atIndex:2];
    if (parameters.length) [encoder setBytes:parameters.bytes length:parameters.length atIndex:0];
    [encoder dispatchThreads:MTLSizeMake(width / 2, height / 2, 1)
       threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
    [encoder endEncoding];
    BOOL hasKey = parameters.reuseKey != NULL;
    VisualParameters key = hasKey ? *parameters.reuseKey : (VisualParameters){0};
    [command addCompletedHandler:^(id<MTLCommandBuffer> finished) {
        CFRelease(y);
        CFRelease(uv);
        @synchronized (self) {
            if (finished.status == MTLCommandBufferStatusCompleted) {
                if (self->_latest) CVPixelBufferRelease(self->_latest);
                self->_latest = frame;
                self->_latestHasKey = hasKey;
                if (hasKey) self->_latestKey = key;
            } else {
                NSLog(@"Espectro Metal: %@", finished.error);
                CVPixelBufferRelease(frame);
                self->_failed = YES;
            }
            self->_rendering = NO;
        }
    }];
    [command commit];
    return YES;
}

- (BOOL)canReuseFrameWithWidth:(size_t)width height:(size_t)height key:(const VisualParameters *)key {
    // Only a completed frame can satisfy a request, including after a resize
    // or when playback stops while a different frame is still in flight.
    return key && _latest && _latestHasKey
        && CVPixelBufferGetWidth(_latest) == width
        && CVPixelBufferGetHeight(_latest) == height
        && memcmp(key, &_latestKey, sizeof(*key)) == 0;
}

- (CVPixelBufferRef)copyFrameWithWidth:(size_t)width
                               height:(size_t)height
                           parameters:(ComputeParameters)parameters
                          prepareImage:(PrepareImage)prepareImage
                               failed:(bool *)failed {
    @synchronized (self) {
        if (!_rendering && !_failed
            && ![self canReuseFrameWithWidth:width height:height key:parameters.reuseKey]) {
            _rendering = YES;
            if (![self submitWithWidth:width height:height parameters:parameters prepareImage:prepareImage]) {
                _failed = YES;
                _rendering = NO;
            }
        }
        *failed = _failed;
        return _latest ? CVPixelBufferRetain(_latest) : NULL;
    }
}

- (CVPixelBufferRef)copyBrainWithWidth:(size_t)width height:(size_t)height
                                frame:(const BrainFrame *)frame impulses:(const BrainImpulse *)impulses
                                count:(size_t)impulseCount failed:(bool *)failed {
    EspectroBrainRenderer *brain = _renderer;
    return [self copyFrameWithWidth:width height:height parameters:(ComputeParameters){0}
        prepareImage:^id<MTLTexture>(id<MTLCommandBuffer> command, size_t w, size_t h) {
            return [brain encodeIn:command width:w height:h frame:frame impulses:impulses count:impulseCount];
        } failed:failed];
}

- (CVPixelBufferRef)copyForestWithWidth:(size_t)width height:(size_t)height
                                 frame:(const ForestFrame *)frame runs:(const ForestRun *)runs
                         instanceCount:(uint32_t)instanceCount failed:(bool *)failed {
    EspectroForestRenderer *forest = _renderer;
    CVPixelBufferRef image = [self copyFrameWithWidth:width height:height parameters:(ComputeParameters){0}
        prepareImage:^id<MTLTexture>(id<MTLCommandBuffer> command, size_t w, size_t h) {
            return [forest encodeIn:command width:w height:h frame:frame runs:runs instanceCount:instanceCount];
        } failed:failed];
    if (image && (CVPixelBufferGetWidth(image) != width || CVPixelBufferGetHeight(image) != height)) {
        CVPixelBufferRelease(image);
        return NULL;
    }
    return image;
}
@end

void *espectro_metal_create(const char *source, size_t length, const char *kernel_name,
                            bool apple_tribute, const uint8_t *image, size_t image_length) {
    @autoreleasepool {
        NSString *shader = [[NSString alloc] initWithBytes:source length:length encoding:NSUTF8StringEncoding];
        NSString *kernelName = [NSString stringWithUTF8String:kernel_name];
        NSError *error = nil;
        EspectroMetalSurface *surface = [[EspectroMetalSurface alloc] initWithSource:shader kernelName:kernelName
            appleTribute:apple_tribute
            imageData:image_length ? [NSData dataWithBytes:image length:image_length] : nil
            rendererFactory:nil error:&error];
        if (!surface && error) NSLog(@"Espectro Metal: %@", error);
        return (__bridge_retained void *)surface;
    }
}

CVPixelBufferRef espectro_metal_frame(void *surface, size_t width, size_t height,
                                      const VisualParameters *parameters, bool reuse_unchanged,
                                      bool *failed) {
    @autoreleasepool {
        return [(__bridge EspectroMetalSurface *)surface copyFrameWithWidth:width height:height
            parameters:(ComputeParameters){parameters, sizeof(*parameters), reuse_unchanged ? parameters : NULL}
            prepareImage:nil failed:failed];
    }
}

CVPixelBufferRef espectro_bars_frame(void *surface, size_t width, size_t height,
                                     const BarsParameters *parameters, bool *failed) {
    @autoreleasepool {
        CVPixelBufferRef image = [(__bridge EspectroMetalSurface *)surface copyFrameWithWidth:width height:height
            parameters:(ComputeParameters){.bytes = parameters, .length = sizeof(*parameters)}
            prepareImage:nil failed:failed];
        if (image && (CVPixelBufferGetWidth(image) != width || CVPixelBufferGetHeight(image) != height)) {
            CVPixelBufferRelease(image);
            return NULL;
        }
        return image;
    }
}

void *espectro_brain_create(const char *source, size_t length,
                            const BrainNeuron *neurons, size_t neuron_count,
                            const uint32_t (*edges)[2], size_t edge_count) {
    @autoreleasepool {
        NSString *shader = [[NSString alloc] initWithBytes:source length:length encoding:NSUTF8StringEncoding];
        NSError *error = nil;
        EspectroMetalSurface *surface = [[EspectroMetalSurface alloc] initWithSource:shader
            kernelName:@"surface_rgb" appleTribute:NO imageData:nil
            rendererFactory:^id(id<MTLDevice> device, id<MTLLibrary> library, NSError **factoryError) {
                return [[EspectroBrainRenderer alloc] initWithDevice:device library:library
                    neurons:neurons count:neuron_count edges:edges count:edge_count error:factoryError];
            } error:&error];
        if (!surface && error) NSLog(@"Espectro Metal (Cerebro 3D): %@", error);
        return (__bridge_retained void *)surface;
    }
}

CVPixelBufferRef espectro_brain_frame(void *surface, size_t width, size_t height,
                                      const BrainFrame *frame, const BrainImpulse *impulses,
                                      size_t impulse_count, bool *failed) {
    @autoreleasepool {
        return [(__bridge EspectroMetalSurface *)surface copyBrainWithWidth:width height:height
            frame:frame impulses:impulses count:impulse_count failed:failed];
    }
}

void *espectro_forest_create(const char *source, size_t length,
                             const ForestRect *rectangles, size_t rectangle_count) {
    @autoreleasepool {
        NSString *shader = [[NSString alloc] initWithBytes:source length:length encoding:NSUTF8StringEncoding];
        NSError *error = nil;
        EspectroMetalSurface *surface = [[EspectroMetalSurface alloc] initWithSource:shader
            kernelName:@"surface_rgb" appleTribute:NO imageData:nil
            rendererFactory:^id(id<MTLDevice> device, id<MTLLibrary> library, NSError **factoryError) {
                return [[EspectroForestRenderer alloc] initWithDevice:device library:library
                    rectangles:rectangles count:rectangle_count error:factoryError];
            } error:&error];
        if (!surface && error) NSLog(@"Espectro Metal (Bosque 32 bits): %@", error);
        return (__bridge_retained void *)surface;
    }
}

CVPixelBufferRef espectro_forest_frame(void *surface, size_t width, size_t height,
                                       const ForestFrame *frame, const ForestRun *runs,
                                       uint32_t instance_count, bool *failed) {
    @autoreleasepool {
        return [(__bridge EspectroMetalSurface *)surface copyForestWithWidth:width height:height
            frame:frame runs:runs instanceCount:instance_count failed:failed];
    }
}

void espectro_metal_destroy(void *surface) {
    CFBridgingRelease(surface);
}
