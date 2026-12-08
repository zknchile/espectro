#include <metal_stdlib>
using namespace metal;

// Match the canvas's separately rounded scale and translation operations.
#pragma clang fp contract(off)

struct ForestRect {
    float2 origin;
    float2 size;
    uint color;
    uint full_width;
};

struct ForestRun {
    uint first_instance;
    uint first_rect;
    float2 offset;
};

struct ForestFrame {
    float2 origin;
    float2 device_size;
    float device_scale;
    float art_scale;
    float art_width;
    uint run_count;
};

struct ForestVertex {
    float4 position [[position]];
    float3 color;
};

vertex ForestVertex forest_vertex(
    uint corner [[vertex_id]], uint instance [[instance_id]],
    const device ForestRect* rectangles [[buffer(0)]],
    const device ForestRun* runs [[buffer(1)]],
    constant ForestFrame& frame [[buffer(2)]]
) {
    // Each run selects one cached tile or sprite. Instance order is the
    // original back-to-front drawing order, including overlapping tiles.
    uint first = 0;
    uint last = frame.run_count;
    while (last - first > 1) {
        uint middle = (first + last) / 2;
        if (runs[middle].first_instance <= instance) {
            first = middle;
        } else {
            last = middle;
        }
    }
    ForestRun run = runs[first];
    ForestRect rect = rectangles[run.first_rect + instance - run.first_instance];
    float2 size = rect.size;
    if (rect.full_width) size.x = frame.art_width;
    constexpr float2 corners[] = {float2(0, 0), float2(0, 1), float2(1, 0), float2(1, 1)};
    float2 coordinate = rect.origin + run.offset + corners[corner] * size;
    float2 pixel = round((frame.origin + coordinate * frame.art_scale) * frame.device_scale);
    float2 origin = frame.origin * frame.device_scale;
    float2 surface_origin = copysign(ceil(abs(origin) - 0.5), origin);
    float2 ndc = (pixel - surface_origin) * float2(2, -2) / frame.device_size + float2(-1, 1);
    uint3 color = (uint3(rect.color) >> uint3(16, 8, 0)) & 255;
    return {float4(ndc, 0, 1), float3(color) / 255.0};
}

fragment float4 forest_fragment(ForestVertex input [[stage_in]]) {
    return float4(input.color, 1.0);
}
