#include <metal_stdlib>
using namespace metal;

struct Ripple {
    float radius;
    float intensity;
};

struct VisualParameters {
    float travel;
    float time;
    float bass;
    float treble;
    float pulse;
    float displacement;
    Ripple ripples[5];
};

constant float tau = 6.28318530718;

float grid_line(float coordinate, float width, float softness) {
    float distance_to_line = abs(fract(coordinate + 0.5) - 0.5);
    return 1.0 - smoothstep(width, width + softness, distance_to_line);
}

float3 shade_tunnel(float2 position, float2 resolution, constant VisualParameters& p) {
    float2 screen = (2.0 * position - resolution) / resolution.y;
    float2 center = float2(0.18 * sin(p.time), 0.105 * cos(p.time * 2.0));
    float2 ray = screen - center;
    float radius = max(0.028, length(ray));
    float angle = atan2(ray.y, ray.x);
    float twist = 0.46 * log(radius + 0.15) + 0.22 * sin(p.time);
    float azimuth = angle + twist;
    float warp = 1.0 + 0.09 * cos(5.0 * azimuth) + 0.07 * sin(3.0 * angle + log(radius + 0.15));
    float aperture = 0.85 + 0.22 * p.bass + 0.13 * p.pulse;
    float depth = (5.4 * aperture * warp) / (radius + 0.08);
    float axial = depth + p.travel;

    // The width in texture space increases as rings recede into the vanishing point.
    float ring_aa = clamp(depth / (radius + 0.08) / resolution.y, 0.013, 0.22);
    float rib = grid_line(axial, 0.024 + 0.023 * p.pulse, ring_aa);
    float rib_glow = grid_line(axial, 0.045, 0.19);
    float spine_coordinate = azimuth / tau * 14.0 - 0.11 * depth;
    float spine = grid_line(spine_coordinate, 0.02, 0.05 + ring_aa * 0.3);
    float spine_glow = grid_line(spine_coordinate, 0.025, 0.2);

    float tide = 0.5 + 0.5 * cos(2.0 * azimuth - tau * axial / 12.0);
    float3 plum = float3(0.44, 0.14, 0.92);
    float3 blue = float3(0.13, 0.30, 0.95);
    float3 mint = float3(0.20, 0.97, 0.91);
    float3 palette = mix(plum, mint, smoothstep(0.08, 0.98, tide));
    float panel = 0.38 + 0.62 * pow(0.5 + 0.5 * cos(tau * (spine_coordinate + 0.15)), 2.0);
    float moving_light = 0.55 + 0.45 * cos(tau * axial / 8.0 + 2.0 * azimuth);
    float filament = spine * grid_line(axial + 0.23, 0.015, 0.055 + ring_aa);

    float3 color = float3(0.028, 0.022, 0.076);
    color += mix(blue, palette, 0.35) * (0.14 + 0.17 * p.bass) * panel * moving_light;
    color += palette * (0.22 + 0.22 * p.pulse) * rib_glow * panel;
    color += palette * (0.47 + 0.36 * p.pulse) * rib * (0.35 + 0.65 * panel);
    color += blue * 0.23 * spine_glow;
    color += palette * (0.16 + 0.24 * p.treble) * spine;
    color += float3(0.82, 0.91, 1.0) * (0.15 + 0.54 * p.treble) * filament;

    float far_fade = smoothstep(0.075, 0.46, radius);
    float edge_fade = 1.0 - 0.42 * smoothstep(0.55, 1.9, length(screen * float2(0.76, 0.9)));
    float halo = 0.07 * exp(-abs(radius - 0.30) * 7.0) * (0.8 + p.pulse);
    return clamp(color * far_fade * edge_fade + blue * halo, 0.0, 1.0);
}

kernel void tunnel(
    texture2d<float, access::write> luma [[texture(0)]],
    texture2d<float, access::write> chroma [[texture(1)]],
    constant VisualParameters& parameters [[buffer(0)]],
    uint2 block [[thread_position_in_grid]]
) {
    float2 resolution = float2(luma.get_width(), luma.get_height());
    // Core Video surfaces in GPUI use full-range BT.601. Average chroma over each 2x2 block.
    float2 uv_sum = float2(0.0);
    for (uint y = 0; y < 2; ++y) {
        for (uint x = 0; x < 2; ++x) {
            uint2 pixel = block * 2 + uint2(x, y);
            float3 rgb = shade_tunnel(float2(pixel) + 0.5, resolution, parameters);
            float l = dot(rgb, float3(0.299, 0.587, 0.114));
            luma.write(float4(l, 0.0, 0.0, 1.0), pixel);
            uv_sum += float2((rgb.b - l) / 1.772, (rgb.r - l) / 1.402);
        }
    }
    chroma.write(float4(0.5 + 0.25 * uv_sum, 0.0, 1.0), block);
}
