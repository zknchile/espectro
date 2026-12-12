#include <metal_stdlib>
using namespace metal;

struct SceneClock {
    float travel;
    float time;
};

constexpr sampler photo_sampler(coord::normalized, address::clamp_to_edge, filter::linear);
constant float animation_turn = 6.2831853;

float rain_random(float seed) {
    float p = fract(seed * 0.1031);
    p *= p + 33.33;
    return fract(p * (p + p));
}

float rain_streak(float across, float above_tip, float trail, float width, float aa) {
    float edge = 1.0 - smoothstep(width, width + aa, abs(across));
    float tail = 1.0 - smoothstep(0.10 * trail, trail, above_tip);
    return edge * tail * smoothstep(-aa, 0.20 * trail, above_tip);
}

float falling_rain(float2 uv, float phase, float columns, float speed, float trail, float aa) {
    float slanted_x = uv.x - 0.065 * uv.y;
    float column = floor(slanted_x * columns);
    float center = (column + mix(0.20, 0.80, rain_random(column + columns))) / columns;
    float seed = rain_random(column + 7.3 * columns);
    float rate = speed + floor(39.0 * seed);
    float tip = fract(rate * phase / animation_turn + seed) * 1.22 - 0.11;
    float strength = 0.48 + 0.52 * rain_random(column + 1.3 * columns);
    return strength * rain_streak(slanted_x - center, tip - uv.y, trail, 0.42 * aa, aa);
}

struct FernRain {
    float2 bend;
    float glints;
};

struct LeafImpact {
    float2 point;
    float rate;
    float offset;
};

constant LeafImpact leaf_impacts[] = {
    {float2(0.086, 0.788), 211.0, 0.90},
    {float2(0.179, 0.866), 173.0, 0.33},
    {float2(0.893, 0.725), 193.0, 0.70},
    {float2(0.952, 0.677), 179.0, 0.08},
};

FernRain fern_rain(float2 uv, float phase, float aa) {
    FernRain result = {float2(0.0), 0.0};
    if (uv.y < 0.40 || (uv.x > 0.27 && uv.x < 0.77)) return result;

    for (uint i = 0; i < sizeof(leaf_impacts) / sizeof(leaf_impacts[0]); ++i) {
        LeafImpact impact = leaf_impacts[i];
        float2 local = uv - impact.point;
        if (abs(local.x) > 0.095 || local.y > 0.08 || local.y < -0.28) continue;
        float period = 120.0 * animation_turn / impact.rate;
        float age = period * fract(impact.rate * phase / animation_turn + impact.offset);
        float arrival = period - age;

        // The falling drop, leaf deflection and splash all share this impact time.
        if (arrival < 0.45) {
            float2 tip = float2(-0.035, -0.52) * arrival;
            result.glints += 0.30 * rain_streak(local.x - tip.x + 0.065 * (tip.y - local.y),
                                                tip.y - local.y, 0.030, 0.52 * aa, aa);
        }
        if (age < 0.65) {
            float2 p = local / float2(0.073, 0.058);
            float reach = 1.0 - smoothstep(0.07, 1.0, dot(p, p));
            float flex = reach * sin(22.0 * age) * exp(-5.4 * age)
                       * (1.0 - smoothstep(0.42, 0.65, age));
            result.bend += flex * float2(i < 2 ? 0.004 : -0.004, 0.013);
        }
        if (age < 0.26 && abs(local.x) < 0.028 && abs(local.y) < 0.032) {
            float fade = 1.0 - smoothstep(0.09, 0.26, age);
            for (int j = -1; j <= 1; ++j) {
                float2 bead = float2(float(j) * 0.095 * age,
                                     age * (0.52 * age - 0.18 - 0.030 * float(j)));
                float dot_edge = length((local - bead) * float2(1.6, 1.0));
                result.glints += 0.33 * fade * (1.0 - smoothstep(0.0008, 0.0022 + aa, dot_edge));
            }
        }
    }
    return result;
}

float2 fern_coordinates(float2 uv, float phase) {
    // Localize the sway to the fronds that frame the bottom of the image.
    float2 left = (uv - float2(0.107, 0.840)) / float2(0.165, 0.145);
    float2 right = (uv - float2(0.935, 0.708)) / float2(0.172, 0.112);
    float left_leaf = 1.0 - smoothstep(0.18, 1.0, dot(left, left));
    float right_leaf = 1.0 - smoothstep(0.15, 1.0, dot(right, right));
    float edge_fade = smoothstep(0.0, 0.028, uv.x) * (1.0 - smoothstep(0.972, 1.0, uv.x));
    float left_bend = left_leaf * sin(68.0 * phase + 8.0 * uv.y);
    float right_bend = right_leaf * sin(54.0 * phase - 12.0 * uv.y);
    return uv - edge_fade * (left_bend * float2(0.0028, 0.0009)
                          + right_bend * float2(0.0022, -0.0009));
}

float3 forest_mist(float3 color, float2 uv, float phase) {
    if (uv.y <= 0.34 || uv.y >= 0.675) return color;

    // Keep the mist in the middle distance, behind the darker trunks and ferns.
    float broad = 13.0 * uv.x - 13.0 * phase;
    float detail = 26.0 * uv.x - 26.0 * phase;
    float low = (uv.y - 0.548 - 0.017 * sin(broad + 0.6)) / 0.045;
    float high = (uv.y - 0.475 - 0.023 * sin(broad - 0.7)) / 0.067;
    float low_density = 0.035 + 0.24 * smoothstep(-0.52, 0.89, sin(broad) + 0.28 * sin(detail));
    float high_density = 0.015 + 0.22 * smoothstep(-0.24, 0.96, sin(detail + 1.2));
    float distance = smoothstep(0.18, 0.34, uv.x) * (1.0 - smoothstep(0.67, 0.86, uv.x))
                   * smoothstep(0.34, 0.41, uv.y) * (1.0 - smoothstep(0.60, 0.675, uv.y));
    // A distinct bank crosses the path and fades before the cycle repeats.
    float transit = fract(phase * (25.0 / 6.2831853) + 0.30);
    float offset = (uv.x - mix(0.12, 0.88, transit)) / 0.118;
    float bank_height = 0.523 + 0.018 * sin(1.3 * offset + 1.2);
    float rise = (uv.y - bank_height) / 0.038;
    float envelope = smoothstep(0.02, 0.20, transit) * (1.0 - smoothstep(0.78, 0.98, transit));
    float bank = 0.49 * envelope * exp(-offset * offset - rise * rise);
    float opacity = distance * (low_density * exp(-low * low) + high_density * exp(-high * high) + bank);
    return mix(color, float3(0.73, 0.77, 0.77), opacity);
}

kernel void rain_forest(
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
    float aa = crop.x / resolution.x;
    float2 uv_sum = float2(0.0);
    for (uint y = 0; y < 2; ++y) {
        for (uint x = 0; x < 2; ++x) {
            uint2 pixel = block * 2 + uint2(x, y);
            float2 uv = ((float2(pixel) + 0.5) / resolution - 0.5) * crop + 0.5;
            FernRain impacts = fern_rain(uv, phase, aa);
            float3 color = image.sample(photo_sampler, fern_coordinates(uv, phase) - impacts.bend).rgb;
            float3 rgb = forest_mist(color, uv, phase);
            float distant = falling_rain(uv, phase, 57.0, 219.0, 0.019, aa);
            float nearby = falling_rain(uv, phase, 25.0, 309.0, 0.033, aa);
            float rain = saturate(0.20 * distant + 0.31 * nearby + impacts.glints);
            rgb = mix(rgb, float3(0.77, 0.85, 0.84), rain);
            float l = dot(rgb, float3(0.299, 0.587, 0.114));
            luma.write(float4(l, 0.0, 0.0, 1.0), pixel);
            uv_sum += float2((rgb.b - l) / 1.772, (rgb.r - l) / 1.402);
        }
    }
    chroma.write(float4(0.5 + 0.25 * uv_sum, 0.0, 1.0), block);
}
