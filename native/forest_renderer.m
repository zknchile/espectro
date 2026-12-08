#import "forest_renderer.h"

_Static_assert(sizeof(ForestRect) == 24, "ForestRect layout");
_Static_assert(sizeof(ForestRun) == 16, "ForestRun layout");
_Static_assert(sizeof(ForestFrame) == 32, "ForestFrame layout");

@implementation EspectroForestRenderer {
    id<MTLRenderPipelineState> _pipeline;
    id<MTLBuffer> _rectangles, _runs;
    id<MTLTexture> _image;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library
                    rectangles:(const ForestRect *)rectangles count:(size_t)rectangleCount
                         error:(NSError **)error {
    self = [super init];
    if (!self) return nil;

    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.vertexFunction = [library newFunctionWithName:@"forest_vertex"];
    descriptor.fragmentFunction = [library newFunctionWithName:@"forest_fragment"];
    descriptor.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    _pipeline = [device newRenderPipelineStateWithDescriptor:descriptor error:error];
    _rectangles = [device newBufferWithBytes:rectangles
                                     length:rectangleCount * sizeof(*rectangles) options:0];
    return _pipeline && _rectangles ? self : nil;
}

- (id<MTLTexture>)encodeIn:(id<MTLCommandBuffer>)command width:(size_t)width height:(size_t)height
                     frame:(const ForestFrame *)frame runs:(const ForestRun *)runs
             instanceCount:(uint32_t)instanceCount {
    id<MTLDevice> device = _pipeline.device;
    if (_image.width != width || _image.height != height) {
        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
            width:width height:height mipmapped:NO];
        descriptor.storageMode = MTLStorageModePrivate;
        descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        _image = [device newTextureWithDescriptor:descriptor];
    }
    size_t bytes = sizeof(*runs) * frame->runCount;
    if (_runs.length < bytes) {
        _runs = [device newBufferWithLength:MAX(bytes, 4096) options:MTLResourceStorageModeShared];
    }
    if (!_image || !_runs) return nil;
    // The enclosing surface keeps at most one command in flight.
    memcpy(_runs.contents, runs, bytes);

    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    MTLRenderPassColorAttachmentDescriptor *color = pass.colorAttachments[0];
    color.texture = _image;
    // The canvas can leave a border pixel uncovered at a half-pixel origin.
    color.loadAction = MTLLoadActionClear;
    color.clearColor = MTLClearColorMake(13.0 / 255.0, 21.0 / 255.0, 17.0 / 255.0, 1.0);
    color.storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> encoder = [command renderCommandEncoderWithDescriptor:pass];
    if (!encoder) return nil;
    [encoder setRenderPipelineState:_pipeline];
    [encoder setVertexBuffer:_rectangles offset:0 atIndex:0];
    [encoder setVertexBuffer:_runs offset:0 atIndex:1];
    [encoder setVertexBytes:frame length:sizeof(*frame) atIndex:2];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0
                vertexCount:4 instanceCount:instanceCount];
    [encoder endEncoding];
    return _image;
}
@end
