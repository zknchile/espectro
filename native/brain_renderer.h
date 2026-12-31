#import <Metal/Metal.h>

typedef struct {
    float position[3];
    float occlusion, normal[3];
} BrainVertex;

typedef struct {
    float center[3];
    uint32_t band;
    float radius, intensity;
} BrainCloud;

typedef struct {
    float viewport[2], yaw[2], pitch[2], levels[3];
    float projection_scale, phase, discharge, reveal, padding;
} BrainFrame;

typedef struct {
    float start[3], end[3];
    uint32_t band, kind, parent;
} BrainConnection;

@interface EspectroBrainRenderer : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library
                       vertices:(const BrainVertex *)vertices count:(size_t)vertexCount
                         indices:(const uint32_t *)indices count:(size_t)indexCount
                           links:(const BrainConnection *)links count:(size_t)linkCount
                         error:(NSError **)error;
- (id<MTLTexture>)encodeIn:(id<MTLCommandBuffer>)command width:(size_t)width height:(size_t)height
                     frame:(const BrainFrame *)frame impulses:(const BrainCloud *)impulses
                     count:(size_t)impulseCount;
@end
