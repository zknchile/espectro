#include <metal_stdlib>
using namespace metal;

struct SceneClock {
    float travel;
    float time;
};

constexpr sampler photo_sampler(coord::normalized, address::clamp_to_edge, filter::linear);

// Shoreline traced against the foam in the source photo, from foreground to headland.
constant float2 shore_curve[] = {
    float2(0.00, 0.961), float2(0.14, 0.887), float2(0.26, 0.811),
    float2(0.40, 0.745), float2(0.53, 0.696), float2(0.635, 0.632),
    float2(0.70, 0.592), float2(0.76, 0.548), float2(0.83, 0.500),
    float2(0.90, 0.474), float2(0.95, 0.454), float2(0.98, 0.432),
    float2(1.00, 0.426)
};

float shore_height(float x) {
    for (uint i = 1; i < sizeof(shore_curve) / sizeof(shore_curve[0]); ++i) {
        float2 next = shore_curve[i];
        if (x <= next.x) {
            float2 previous = shore_curve[i - 1];
            return mix(previous.y, next.y, (x - previous.x) / (next.x - previous.x));
        }
    }
    return 0.426;
}

float3 shade_clouds(texture2d<float, access::sample> image, float2 uv, float phase) {
    // Fade before the headland and horizon so the silhouettes stay fixed.
    float sky = 1.0 - smoothstep(0.248, 0.326, uv.y);
    float sides = smoothstep(0.009, 0.102, uv.x) * (1.0 - smoothstep(0.898, 0.991, uv.x));
    float height = smoothstep(0.08, 0.28, uv.y);
    float2 travel = sky * sides * float2(mix(0.160, 0.100, height), 0.0025 * height);

    // Overlap successive sweeps to keep the change of cycle gentle.
    float cycle = phase * (54.0 / 6.2831853) + 0.08;
    float primary = fract(cycle + 0.5) - 0.5;
    float3 clouds = image.sample(photo_sampler, uv - travel * primary).rgb;
    float blend = smoothstep(0.30, 0.49, abs(primary));
    if (blend == 0.0 || travel.x == 0.0) return clouds;
    float secondary = fract(cycle) - 0.5;
    return mix(clouds, image.sample(photo_sampler, uv - travel * secondary).rgb, blend);
}

float3 shade_coast(texture2d<float, access::sample> image, float2 uv, float phase) {
    if (uv.y < 0.326) return shade_clouds(image, uv, phase);
    float3 original = image.sample(photo_sampler, uv).rgb;
    if (uv.y <= 0.422) return original;

    float shore = shore_height(uv.x);
    float inland = uv.y - shore;
    if (inland >= 0.075) return original;

    float horizon_fade = smoothstep(0.422, 0.475, uv.y);
    float foreground = smoothstep(0.46, 0.96, uv.y);
    float edge_fade = smoothstep(0.0, 0.028, uv.x) * (1.0 - smoothstep(0.963, 1.0, uv.x));
    float shore_zone = 1.0 - smoothstep(0.007, 0.075, abs(inland));
    float water_zone = 1.0 - smoothstep(-0.018, 0.023, inland);

    // Translate the existing foam and wet-sand boundary along the slope of the beach.
    float incoming = 96.0 * phase - 3.4 * uv.x;
    float surge = sin(incoming) + 0.16 * sin(2.0 * incoming + 0.9);
    float runup = shore_zone * (0.004 + 0.017 * foreground) * surge;

    // Low, irregular swells deform the live surface farther out.
    float wave_angle = 84.0 * inland - 147.0 * phase + 6.0 * uv.x;
    float swell = sin(wave_angle) + 0.32 * sin(1.63 * 84.0 * inland - 192.0 * phase - 4.2 * uv.x);
    float water_shift = water_zone * (0.0012 + 0.0040 * foreground) * swell;
    float2 shift = horizon_fade * float2(
        edge_fade * (0.46 * runup + 0.70 * water_shift),
        runup + water_shift
    );
    float3 color = image.sample(photo_sampler, uv - shift).rgb;

    // Broken highlights ride the wave crests just seaward of the moving foam.
    float crest = smoothstep(0.52, 0.99, sin(wave_angle + 0.46 * sin(36.0 * uv.x)));
    float broken = 0.28 + 0.72 * smoothstep(-0.33, 0.82,
        sin(42.0 * uv.x + 1.7 * sin(16.0 * uv.x) + 0.4 * swell));
    float surf = smoothstep(-0.22, -0.07, inland) * (1.0 - smoothstep(-0.020, 0.006, inland));
    float glint = 0.093 * crest * broken * surf * horizon_fade;
    return mix(color, float3(0.84, 0.88, 0.89), glint);
}

kernel void overcast_coast(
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
            float3 rgb = shade_coast(image, uv, phase);
            float l = dot(rgb, float3(0.299, 0.587, 0.114));
            luma.write(float4(l, 0.0, 0.0, 1.0), pixel);
            uv_sum += float2((rgb.b - l) / 1.772, (rgb.r - l) / 1.402);
        }
    }
    chroma.write(float4(0.5 + 0.25 * uv_sum, 0.0, 1.0), block);
}
