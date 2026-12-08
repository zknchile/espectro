#import <Metal/Metal.h>

typedef struct {
    float origin[2], size[2];
    uint32_t color, fullWidth;
} ForestRect;

typedef struct {
    uint32_t firstInstance, firstRect;
    float offset[2];
} ForestRun;

typedef struct {
    float origin[2], deviceSize[2];
    float deviceScale, artScale, artWidth;
    uint32_t runCount;
} ForestFrame;

@interface EspectroForestRenderer : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library
                    rectangles:(const ForestRect *)rectangles count:(size_t)rectangleCount
                         error:(NSError **)error;
- (id<MTLTexture>)encodeIn:(id<MTLCommandBuffer>)command width:(size_t)width height:(size_t)height
                     frame:(const ForestFrame *)frame runs:(const ForestRun *)runs
             instanceCount:(uint32_t)instanceCount;
@end
