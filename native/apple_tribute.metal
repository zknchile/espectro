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

float water_ripples(float2 position, constant VisualParameters& p) {
    float distance = length(position * float2(1.0, 1.08));
    // The wave front catches light. A broader, dimmer band follows it.
    float light = 0.0;
    for (uint i = 0; i < 5; ++i) {
        Ripple wave = p.ripples[i];
        float front = distance - wave.radius;
        if (wave.intensity <= 0.0 || abs(front) > 0.11) continue;

        float thickness = mix(0.007, 0.014, smoothstep(0.22, 1.02, wave.radius));
        float crest = 1.0 - smoothstep(0.001, thickness, abs(front));
        float sheen = 1.0 - smoothstep(0.0, 0.053, abs(front + 0.008));
        float wake = 1.0 - smoothstep(0.001, thickness * 1.5, abs(front + 0.050));
        float uneven_light = 0.80 + 0.20 * dot(position, float2(-0.62, -0.78))
                                           / max(distance, 0.01);
        light += wave.intensity * uneven_light * (0.29 * crest + 0.11 * sheen + 0.092 * wake);
    }
    return min(light, 0.58);
}

float shade_apple(
    float2 pixel,
    float2 resolution,
    constant VisualParameters& p,
    texture2d<float, access::sample> logo
) {
    constexpr sampler mask_sampler(coord::normalized, address::clamp_to_zero, filter::linear);
    // Keep the flat silhouette centered at rest. Move it in depth and stretch
    // the central area more than the edge as the membrane flexes.
    float2 position = (pixel - resolution * 0.5) / min(resolution.x, resolution.y);
    const float water = water_ripples(position, p);
    const float zoom = 0.67 + 0.135 * p.displacement;
    float2 point = position / zoom;
    if (max(abs(point.x), abs(point.y)) > 0.58) return water;

    float radius_sq = dot(point, point);
    float flex = p.displacement * exp(-4.5 * radius_sq);
    float2 uv = 0.5 + point * float2(1.0 - 0.15 * flex, 1.0 - 0.27 * flex);
    const float mask = logo.sample(mask_sampler, uv).r;
    if (mask <= 0.0) return water;

    // The moving highlight and concentric ripples follow the curvature of the cone.
    float2 light_center = float2(-0.24, -0.31) + p.displacement * float2(0.15, 0.24);
    float2 light_distance = (point - light_center) * float2(0.92, 1.25);
    float highlight = exp(-5.6 * dot(light_distance, light_distance));
    float radius = sqrt(radius_sq);
    float ripple = cos(42.0 * radius - p.time * 3.0) * exp(-1.4 * radius);
    float light = 0.68 - 0.19 * point.y + 0.29 * highlight
                + (0.052 * p.bass + 0.095 * p.pulse) * ripple
                + 0.12 * flex;
    return mix(water, clamp(light, 0.0, 1.0), mask);
}

kernel void apple_tribute(
    texture2d<float, access::write> luma [[texture(0)]],
    texture2d<float, access::write> chroma [[texture(1)]],
    texture2d<float, access::sample> logo [[texture(2)]],
    constant VisualParameters& parameters [[buffer(0)]],
    uint2 block [[thread_position_in_grid]]
) {
    float2 resolution = float2(luma.get_width(), luma.get_height());
    for (uint y = 0; y < 2; ++y) {
        for (uint x = 0; x < 2; ++x) {
            uint2 pixel = block * 2 + uint2(x, y);
            float l = shade_apple(float2(pixel) + 0.5, resolution, parameters, logo);
            luma.write(float4(l, 0.0, 0.0, 1.0), pixel);
        }
    }
    chroma.write(float4(0.5, 0.5, 0.0, 1.0), block);
}
