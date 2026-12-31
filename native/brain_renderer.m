#import "brain_renderer.h"

_Static_assert(sizeof(BrainVertex) == 28, "BrainVertex layout");
_Static_assert(sizeof(BrainCloud) == 24, "BrainCloud layout");
_Static_assert(sizeof(BrainFrame) == 56, "BrainFrame layout");

_Static_assert(sizeof(BrainConnection) == 36, "BrainConnection layout");

@implementation EspectroBrainRenderer {
    id<MTLRenderPipelineState> _pipeline, _halo, _field, _network;
    id<MTLBuffer> _vertices, _indices, _impulses, _links;
    id<MTLTexture> _image, _multisample;
    size_t _indexCount, _linkCount, _nodeCount;
    uint32_t _haloSamples[2]; // Count and stride in the mesh.
}

- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library
                       vertices:(const BrainVertex *)vertices count:(size_t)vertexCount
                         indices:(const uint32_t *)indices count:(size_t)indexCount
                           links:(const BrainConnection *)links count:(size_t)linkCount
                         error:(NSError **)error {
    self = [super init];
    if (!self) return nil;

    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.vertexFunction = [library newFunctionWithName:@"brain_vertex"];
    descriptor.fragmentFunction = [library newFunctionWithName:@"brain_fragment"];
    descriptor.rasterSampleCount = 4;
    MTLRenderPipelineColorAttachmentDescriptor *color = descriptor.colorAttachments[0];
    color.pixelFormat = MTLPixelFormatBGRA8Unorm;
    // Screen blending lets each fold transmit the light behind it, independent of draw order.
    color.blendingEnabled = YES;
    color.sourceRGBBlendFactor = MTLBlendFactorOneMinusDestinationColor;
    color.destinationRGBBlendFactor = MTLBlendFactorOne;
    color.sourceAlphaBlendFactor = MTLBlendFactorZero;
    color.destinationAlphaBlendFactor = MTLBlendFactorOne;
    _pipeline = [device newRenderPipelineStateWithDescriptor:descriptor error:error];
    if (!_pipeline) return nil;
    descriptor.vertexFunction = [library newFunctionWithName:@"halo_vertex"];
    descriptor.fragmentFunction = [library newFunctionWithName:@"halo_fragment"];
    _halo = [device newRenderPipelineStateWithDescriptor:descriptor error:error];
    if (!_halo) return nil;
    descriptor.vertexFunction = [library newFunctionWithName:@"field_vertex"];
    descriptor.fragmentFunction = [library newFunctionWithName:@"field_fragment"];
    _field = [device newRenderPipelineStateWithDescriptor:descriptor error:error];
    if (!_field) return nil;
    descriptor.vertexFunction = [library newFunctionWithName:@"network_vertex"];
    descriptor.fragmentFunction = [library newFunctionWithName:@"network_fragment"];
    _network = [device newRenderPipelineStateWithDescriptor:descriptor error:error];
    _links = [device newBufferWithBytes:links length:sizeof(*links)*linkCount options:0];
    _linkCount = linkCount;
    while (_nodeCount < linkCount && links[_nodeCount].kind == 2) ++_nodeCount;
    _vertices = [device newBufferWithBytes:vertices length:vertexCount * sizeof(*vertices) options:0];
    _indices = [device newBufferWithBytes:indices length:indexCount * sizeof(*indices) options:0];
    _indexCount = indexCount;
    // Bound the number of overlapping halos at high mesh resolutions.
    _haloSamples[0] = (uint32_t)MIN(vertexCount, 720);
    _haloSamples[1] = (uint32_t)(vertexCount / MAX(_haloSamples[0], 1));
    return _network && _links && _vertices && _indices ? self : nil;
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
    // Only the resolved image survives this pass. On Apple GPUs keep the
    // four coverage samples in tile memory instead of allocating a 4x target.
    if ([device supportsFamily:MTLGPUFamilyApple1]) {
        descriptor.storageMode = MTLStorageModeMemoryless;
    }
    descriptor.sampleCount = 4;
    descriptor.usage = MTLTextureUsageRenderTarget;
    _multisample = [device newTextureWithDescriptor:descriptor];
    return _image && _multisample;
}

- (id<MTLTexture>)encodeIn:(id<MTLCommandBuffer>)command width:(size_t)width height:(size_t)height
                     frame:(const BrainFrame *)frame impulses:(const BrainCloud *)impulses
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
    [encoder setVertexBytes:frame length:sizeof(*frame) atIndex:2];
    [encoder setRenderPipelineState:_field];
    // Each neuron has seven primary branches with two offshoots each.
    const uint32_t neurons = 12;
    [encoder setVertexBytes:&neurons length:sizeof(neurons) atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:50
              instanceCount:neurons * 7 * 3];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4
              instanceCount:neurons + 420 baseInstance:neurons * 7 * 3];
    [encoder setRenderPipelineState:_pipeline];
    [encoder setVertexBuffer:_vertices offset:0 atIndex:0];
    [encoder setVertexBuffer:_impulses offset:0 atIndex:1];
    uint32_t count = (uint32_t)impulseCount;
    [encoder setVertexBytes:&count length:sizeof(count) atIndex:3];
    [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:_indexCount
                        indexType:MTLIndexTypeUInt32 indexBuffer:_indices indexBufferOffset:0];
    [encoder setRenderPipelineState:_halo];
    [encoder setVertexBytes:_haloSamples length:sizeof(_haloSamples) atIndex:3];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4
              instanceCount:impulseCount + _haloSamples[0]];
    [encoder setRenderPipelineState:_network];
    [encoder setVertexBuffer:_links offset:0 atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4
              instanceCount:_nodeCount];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:66
              instanceCount:_linkCount - _nodeCount baseInstance:_nodeCount];
    // The last four vertex IDs emit a billboard at each receiving synapse.
    [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:66 vertexCount:4
              instanceCount:_linkCount - _nodeCount baseInstance:_nodeCount];
    [encoder endEncoding];
    return _image;
}
@end
