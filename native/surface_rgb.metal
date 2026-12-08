#include <metal_stdlib>
using namespace metal;

void write_surface_pixel(
    texture2d<float, access::write> luma,
    texture2d<float, access::write> chroma,
    float3 rgb,
    uint2 pixel
) {
    // GPUI expects full-range BT.601 with a half-size chroma plane. Each
    // rendered pixel gets its own chroma sample to preserve sharp colored edges.
    float y = dot(rgb, float3(0.299, 0.587, 0.114));
    float2 uv = 0.5 + float2((rgb.b - y) / 1.772, (rgb.r - y) / 1.402);
    chroma.write(float4(uv, 0, 1), pixel);
    luma.write(float4(y), pixel * 2);
    luma.write(float4(y), pixel * 2 + uint2(1, 0));
    luma.write(float4(y), pixel * 2 + uint2(0, 1));
    luma.write(float4(y), pixel * 2 + uint2(1, 1));
}

kernel void surface_rgb(
    texture2d<float, access::write> luma [[texture(0)]],
    texture2d<float, access::write> chroma [[texture(1)]],
    texture2d<float, access::read> image [[texture(2)]],
    uint2 pixel [[thread_position_in_grid]]
) {
    write_surface_pixel(luma, chroma, image.read(pixel).rgb, pixel);
}
