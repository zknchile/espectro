#include <metal_stdlib>
using namespace metal;

struct SceneClock {
    float travel;
    float time;
};

constexpr sampler photo_sampler(coord::normalized, address::clamp_to_edge, filter::linear);

float3 shade_clouds(texture2d<float, access::sample> image, float2 uv, float phase) {
    // Limit the displacement to the bright cloud banks in the source photograph.
    float left = smoothstep(0.012, 0.089, uv.x) * (1.0 - smoothstep(0.35, 0.45, uv.x));
    float high = left * smoothstep(0.088, 0.127, uv.y) * (1.0 - smoothstep(0.169, 0.206, uv.y));
    float low = left * smoothstep(0.169, 0.215, uv.y) * (1.0 - smoothstep(0.247, 0.281, uv.y));
    float right = smoothstep(0.907, 0.942, uv.x) * (1.0 - smoothstep(0.961, 0.996, uv.x))
                * smoothstep(0.164, 0.192, uv.y) * (1.0 - smoothstep(0.211, 0.225, uv.y));

    float2 travel = float2(
        high * 0.115 + low * 0.130 + right * 0.064,
        high * 0.0030 + low * 0.0040 + right * 0.0020
    );
    // Crossfade to a second offset at the end of each sweep to avoid a jump.
    float cycle = phase * (67.0 / 6.2831853) + 0.02;
    float primary = fract(cycle + 0.5) - 0.5;
    float3 clouds = image.sample(photo_sampler, uv - travel * primary).rgb;
    float blend = smoothstep(0.30, 0.49, abs(primary));
    if (blend == 0.0 || travel.x == 0.0) return clouds;
    float secondary = fract(cycle) - 0.5;
    return mix(clouds, image.sample(photo_sampler, uv - travel * secondary).rgb, blend);
}

float3 shore_mist(float3 color, float2 uv, float phase) {
    if (uv.y <= 0.485 || uv.y >= 0.546) return color;

    // Two broad wisps move along the shoreline, with only a little vertical drift.
    float lower_drift = 13.0 * uv.x - 7.0 * phase;
    float upper_drift = 19.0 * uv.x - 11.0 * phase;
    float lower_height = 0.532 + 0.0025 * sin(lower_drift);
    float upper_height = 0.513 + 0.0040 * sin(upper_drift + 1.3);
    float lower = (uv.y - lower_height) / 0.0070;
    float upper = (uv.y - upper_height) / 0.0160;
    float lower_density = 0.05 + 0.35 * smoothstep(-0.40, 0.91, sin(lower_drift + 0.45));
    float upper_density = 0.025 + 0.32 * smoothstep(-0.57, 0.90, sin(upper_drift - 0.8));
    float fade = smoothstep(0.485, 0.506, uv.y) * (1.0 - smoothstep(0.539, 0.546, uv.y));
    float opacity = fade * (lower_density * exp(-lower * lower) + upper_density * exp(-upper * upper));
    return mix(color, float3(0.86, 0.88, 0.88), opacity);
}

float3 shade_lake(texture2d<float, access::sample> image, float2 uv, float phase) {
    // Use source-image coordinates so the animation stays aligned when the window is resized.
    if (uv.y < 0.281) return shade_clouds(image, uv, phase);
    if (uv.y <= 0.548) return shore_mist(image.sample(photo_sampler, uv).rgb, uv, phase);

    float depth = saturate((uv.y - 0.548) / 0.452);
    float strength = smoothstep(0.0, 0.25, depth) * mix(0.36, 1.0, depth);
    float perspective = 64.0 * log(1.0 + 3.6 * depth);
    float wave = sin(perspective + 4.5 * uv.x - 124.0 * phase);
    float cross_wave = sin(1.63 * perspective - 9.0 * uv.x - 91.0 * phase);
    float swell = sin(0.52 * perspective + 11.0 * uv.x - 67.0 * phase);
    float2 ripple_offset = strength * float2(
        0.00355 * wave + 0.00160 * cross_wave,
        0.00240 * swell + 0.00100 * cross_wave
    );
    float3 reflection = image.sample(photo_sampler, uv + ripple_offset).rgb;

    // Break the sheen into patches along each crest so it follows the ripples.
    float crest = smoothstep(0.34, 0.94, wave + 0.26 * cross_wave);
    float trough = smoothstep(0.32, 0.91, -wave + 0.18 * swell);
    float patch = mix(0.29, 1.0, 0.5 + 0.5 * sin(27.0 * uv.x + 0.23 * perspective + 1.2 * swell));
    reflection *= 1.0 - strength * trough * 0.050;
    return mix(reflection, float3(0.79, 0.85, 0.87), strength * patch * crest * 0.115);
}

kernel void calm_lake(
    texture2d<float, access::write> luma [[texture(0)]],
    texture2d<float, access::write> chroma [[texture(1)]],
    texture2d<float, access::sample> image [[texture(2)]],
    constant SceneClock& clock [[buffer(0)]],
    uint2 block [[thread_position_in_grid]]
) {
    float2 resolution = float2(luma.get_width(), luma.get_height());
    float image_aspect = float(image.get_width()) / float(image.get_height());
    float relative_aspect = resolution.x / (resolution.y * image_aspect);
    float2 crop = min(float2(relative_aspect, 1.0 / relative_aspect), 1.0);
    float phase = clock.time / 120.0;
    float2 uv_sum = float2(0.0);
    for (uint y = 0; y < 2; ++y) {
        for (uint x = 0; x < 2; ++x) {
            uint2 pixel = block * 2 + uint2(x, y);
            float2 uv = ((float2(pixel) + 0.5) / resolution - 0.5) * crop + 0.5;
            float3 rgb = shade_lake(image, uv, phase);
            float l = dot(rgb, float3(0.299, 0.587, 0.114));
            luma.write(float4(l, 0.0, 0.0, 1.0), pixel);
            uv_sum += float2((rgb.b - l) / 1.772, (rgb.r - l) / 1.402);
        }
    }
    chroma.write(float4(0.5 + 0.25 * uv_sum, 0.0, 1.0), block);
}
