#import <AppKit/AppKit.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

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

@interface EspectroMetalSurface : NSObject {
    id<MTLCommandQueue> _queue;
    id<MTLComputePipelineState> _pipeline;
    id<MTLTexture> _appleMask;
    CVMetalTextureCacheRef _cache;
    CVPixelBufferPoolRef _pool;
    size_t _width;
    size_t _height;

    // These fields are shared with the Metal completion handler.
    BOOL _rendering;
    BOOL _failed;
    CVPixelBufferRef _latest;
}
- (instancetype)initWithSource:(NSString *)source kernelName:(NSString *)kernelName
                   appleTribute:(bool)appleTribute error:(NSError **)error;
- (CVPixelBufferRef)copyFrameWithWidth:(size_t)width
                               height:(size_t)height
                           parameters:(const VisualParameters *)parameters
                               failed:(bool *)failed CF_RETURNS_RETAINED;
@end

@implementation EspectroMetalSurface

- (instancetype)initWithSource:(NSString *)source kernelName:(NSString *)kernelName
                   appleTribute:(bool)appleTribute error:(NSError **)error {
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
    if (appleTribute) {
        _appleMask = create_apple_mask(device);
        if (!_appleMask) return nil;
    }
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

- (BOOL)submitWithWidth:(size_t)width height:(size_t)height parameters:(const VisualParameters *)parameters {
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
    if (_appleMask) [encoder setTexture:_appleMask atIndex:2];
    [encoder setBytes:parameters length:sizeof(*parameters) atIndex:0];
    [encoder dispatchThreads:MTLSizeMake(width / 2, height / 2, 1)
       threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
    [encoder endEncoding];
    [command addCompletedHandler:^(id<MTLCommandBuffer> finished) {
        CFRelease(y);
        CFRelease(uv);
        @synchronized (self) {
            if (finished.status == MTLCommandBufferStatusCompleted) {
                if (self->_latest) CVPixelBufferRelease(self->_latest);
                self->_latest = frame;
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

- (CVPixelBufferRef)copyFrameWithWidth:(size_t)width
                               height:(size_t)height
                           parameters:(const VisualParameters *)parameters
                               failed:(bool *)failed {
    @synchronized (self) {
        if (!_rendering && !_failed) {
            _rendering = YES;
            if (![self submitWithWidth:width height:height parameters:parameters]) {
                _failed = YES;
                _rendering = NO;
            }
        }
        *failed = _failed;
        return _latest ? CVPixelBufferRetain(_latest) : NULL;
    }
}
@end

void *espectro_metal_create(const char *source, size_t length, const char *kernel_name, bool apple_tribute) {
    @autoreleasepool {
        NSString *shader = [[NSString alloc] initWithBytes:source length:length encoding:NSUTF8StringEncoding];
        NSString *kernelName = [NSString stringWithUTF8String:kernel_name];
        NSError *error = nil;
        EspectroMetalSurface *surface = [[EspectroMetalSurface alloc] initWithSource:shader kernelName:kernelName
                                                                    appleTribute:apple_tribute error:&error];
        if (!surface && error) NSLog(@"Espectro Metal: %@", error);
        return (__bridge_retained void *)surface;
    }
}

CVPixelBufferRef espectro_metal_frame(void *surface, size_t width, size_t height,
                                      const VisualParameters *parameters, bool *failed) {
    @autoreleasepool {
        return [(__bridge EspectroMetalSurface *)surface copyFrameWithWidth:width height:height
                                                        parameters:parameters failed:failed];
    }
}

void espectro_metal_destroy(void *surface) {
    CFBridgingRelease(surface);
}
