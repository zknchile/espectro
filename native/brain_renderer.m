#import "brain_renderer.h"

_Static_assert(sizeof(BrainNeuron) == 16, "BrainNeuron layout");
_Static_assert(sizeof(BrainImpulse) == 24, "BrainImpulse layout");
_Static_assert(sizeof(BrainFrame) == 40, "BrainFrame layout");

typedef struct {
    uint32_t edges, neurons, impulses;
} BrainDraw;

@implementation EspectroBrainRenderer {
    id<MTLRenderPipelineState> _pipeline;
    id<MTLBuffer> _neurons, _edges, _impulses;
    id<MTLTexture> _image, _multisample;
    size_t _neuronCount, _edgeCount;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library
                       neurons:(const BrainNeuron *)neurons count:(size_t)neuronCount
                         edges:(const uint32_t (*)[2])edges count:(size_t)edgeCount
                         error:(NSError **)error {
    self = [super init];
    if (!self) return nil;

    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.vertexFunction = [library newFunctionWithName:@"brain_vertex"];
    descriptor.fragmentFunction = [library newFunctionWithName:@"brain_fragment"];
    descriptor.rasterSampleCount = 4;
    MTLRenderPipelineColorAttachmentDescriptor *color = descriptor.colorAttachments[0];
    color.pixelFormat = MTLPixelFormatBGRA8Unorm;
    color.blendingEnabled = YES;
    color.sourceRGBBlendFactor = MTLBlendFactorOne;
    color.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    color.sourceAlphaBlendFactor = MTLBlendFactorOne;
    color.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    _pipeline = [device newRenderPipelineStateWithDescriptor:descriptor error:error];
    _neurons = [device newBufferWithBytes:neurons length:neuronCount * sizeof(*neurons) options:0];
    _edges = [device newBufferWithBytes:edges length:edgeCount * sizeof(*edges) options:0];
    _neuronCount = neuronCount;
    _edgeCount = edgeCount;
    return _pipeline && _neurons && _edges ? self : nil;
}

- (BOOL)prepareTexturesOfWidth:(size_t)width height:(size_t)height {
    if (_image.width == width && _image.height == height && _multisample) return YES;
    id<MTLDevice> device = _pipeline.device;
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
        width:width height:height mipmapped:NO];
    descriptor.storageMode = MTLStorageModePrivate;
    descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    _image = [device newTextureWithDescriptor:descriptor];
    descriptor.textureType = MTLTextureType2DMultisample;
    descriptor.sampleCount = 4;
    descriptor.usage = MTLTextureUsageRenderTarget;
    _multisample = [device newTextureWithDescriptor:descriptor];
    return _image && _multisample;
}

static void draw_instances(id<MTLRenderCommandEncoder> encoder, BrainDraw draw,
                           NSUInteger vertices, NSUInteger instances) {
    [encoder setVertexBytes:&draw length:sizeof(draw) atIndex:4];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0
                vertexCount:vertices instanceCount:instances];
}

- (id<MTLTexture>)encodeIn:(id<MTLCommandBuffer>)command width:(size_t)width height:(size_t)height
                     frame:(const BrainFrame *)frame impulses:(const BrainImpulse *)impulses
                     count:(size_t)impulseCount {
    if (![self prepareTexturesOfWidth:width height:height]) return nil;
    size_t bytes = MAX(impulseCount, 1) * sizeof(*impulses);
    if (_impulses.length < bytes) {
        _impulses = [_pipeline.device newBufferWithLength:MAX(bytes, 4096)
                                                 options:MTLResourceStorageModeShared];
    }
    if (!_impulses) return nil;
    // The enclosing surface keeps at most one command in flight.
    if (impulseCount) memcpy(_impulses.contents, impulses, bytes);

    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    MTLRenderPassColorAttachmentDescriptor *color = pass.colorAttachments[0];
    color.texture = _multisample;
    color.resolveTexture = _image;
    color.loadAction = MTLLoadActionClear;
    color.storeAction = MTLStoreActionMultisampleResolve;
    color.clearColor = MTLClearColorMake(8.0 / 255.0, 11.0 / 255.0, 24.0 / 255.0, 1.0);
    id<MTLRenderCommandEncoder> encoder = [command renderCommandEncoderWithDescriptor:pass];
    if (!encoder) return nil;
    [encoder setRenderPipelineState:_pipeline];
    [encoder setVertexBuffer:_neurons offset:0 atIndex:0];
    [encoder setVertexBuffer:_edges offset:0 atIndex:1];
    [encoder setVertexBuffer:_impulses offset:0 atIndex:2];
    [encoder setVertexBytes:frame length:sizeof(*frame) atIndex:3];

    // Four depth layers per band for the network, three glow passes per band
    // for the impulses. Metal derives the layer and pass from the instance ID.
    draw_instances(encoder, (BrainDraw){(uint32_t)_edgeCount, (uint32_t)_neuronCount, 0},
                   6, 12 * (_edgeCount + _neuronCount));
    if (impulseCount) {
        draw_instances(encoder, (BrainDraw){0, 0, (uint32_t)impulseCount},
                       18, 9 * impulseCount);
    }
    [encoder endEncoding];
    return _image;
}
@end
