#import <Metal/Metal.h>

typedef struct {
    float position[3];
    uint32_t style;
} BrainNeuron;

typedef struct {
    uint32_t previous, start, end, band;
    float blend, strength;
} BrainImpulse;

typedef struct {
    float viewport[2], yaw[2], pitch[2], levels[3];
    float projection_scale;
} BrainFrame;

@interface EspectroBrainRenderer : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library
                       neurons:(const BrainNeuron *)neurons count:(size_t)neuronCount
                         edges:(const uint32_t (*)[2])edges count:(size_t)edgeCount
                         error:(NSError **)error;
- (id<MTLTexture>)encodeIn:(id<MTLCommandBuffer>)command width:(size_t)width height:(size_t)height
                     frame:(const BrainFrame *)frame impulses:(const BrainImpulse *)impulses
                     count:(size_t)impulseCount;
@end
