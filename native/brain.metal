#include <metal_stdlib>
using namespace metal;

constant uint palette[] = {BAND_COLORS};

float3 band_color(uint band) {
    uint rgb = palette[band];
    float3 tint = float3(rgb >> 16, (rgb >> 8) & 255, rgb & 255) / 255.0;
    // Compensate for the pastel light added by the translucent layers.
    return tint * tint;
}

struct Tissue {
    packed_float3 position;
    float occlusion;
    packed_float3 normal;
};

struct Cloud {
    packed_float3 center;
    uint band;
    float radius;
    float intensity;
};

struct Frame {
    float2 viewport;
    float2 yaw;
    float2 pitch;
    packed_float3 levels;
    float projection_scale;
};

struct Vertex {
    float4 position [[position]];
    float3 normal;
    float3 view;
    float occlusion;
    float3 activity;
};

float3 rotate_brain(float3 p, constant Frame& f) {
    float z = p.z * f.yaw.y - p.x * f.yaw.x;
    return float3(p.x * f.yaw.y + p.z * f.yaw.x,
                  p.y * f.pitch.y - z * f.pitch.x,
                  p.y * f.pitch.x + z * f.pitch.y);
}

float4 project_brain(float3 view, constant Frame& frame) {
    float scale = frame.projection_scale * (1.0 + 0.012 * frame.levels[0]);
    float2 xy = (view.xy - float2(0, -0.04)) * (2.0 * scale / frame.viewport);
    return float4(xy, 0.5 - 0.26 * view.z, 1.0 - view.z / 7.5);
}

vertex Vertex brain_vertex(
    uint index [[vertex_id]],
    const device Tissue* tissue [[buffer(0)]],
    const device Cloud* clouds [[buffer(1)]],
    constant Frame& frame [[buffer(2)]],
    constant uint& count [[buffer(3)]]
) {
    float3 p = tissue[index].position;
    float3 view = rotate_brain(p, frame);
    // Accumulate overlapping Gaussian fields in model space before projection.
    float3 activity = 0;
    for (uint i = 0; i < count; ++i) {
        float3 d = (p - float3(clouds[i].center)) / clouds[i].radius;
        activity[clouds[i].band] += clouds[i].intensity * exp2(-2.2 * dot(d, d));
    }
    return {project_brain(view, frame),
            normalize(rotate_brain(tissue[index].normal, frame)), view, tissue[index].occlusion, activity};
}

fragment float4 brain_fragment(Vertex input [[stage_in]]) {
    float3 n = normalize(input.normal);
    float3 eye = normalize(float3(0, 0, 7.5) - input.view);
    float facing = abs(dot(n, eye));
    float edge = powr(1.0 - saturate(facing), 2.2);
    float transmission = powr(1.0 - saturate(input.occlusion), 0.7)
                       * smoothstep(-1.95, 0.55, input.view.z);
    float warmth = smoothstep(-0.52, 0.73, input.view.y + 0.25 * n.y);
    float3 ice = float3(0.26, 0.62, 1.0);
    float3 peach = float3(1.0, 0.56, 0.40);
    float3 tint = mix(ice, peach, warmth);
    float3 light = tint * (0.14 + 1.12 * edge) + 0.29 * edge * edge;
    // Favor the strongest local signal so overlapping bands retain their hue.
    float3 weights = input.activity * input.activity;
    float3 tintSum = weights.x * band_color(0) + weights.y * band_color(1)
                   + weights.z * band_color(2);
    float3 cloud = tintSum / max(0.00001, weights.x + weights.y + weights.z);
    float glow = 1.0 - exp2(-2.1 * length(input.activity));
    float crease = smoothstep(0.28, 0.86, input.occlusion);
    float3 color = light * (1.0 - 0.78 * glow) + cloud * (0.46 + 1.55 * crease) * glow;
    return float4(color * transmission, 1.0);
}

// Scatter light across nearby folds and slightly beyond the silhouette.
struct Halo {
    float4 position [[position]];
    float2 offset;
    float3 emission;
};

vertex Halo halo_vertex(uint corner [[vertex_id]], uint index [[instance_id]],
                        const device Tissue* tissue [[buffer(0)]],
                        const device Cloud* clouds [[buffer(1)]],
                        constant Frame& frame [[buffer(2)]],
                        constant uint2& samples [[buffer(3)]]) {
    constexpr float2 corners[] = {float2(-1,-1), float2(1,-1), float2(-1,1), float2(1,1)};
    // Soft backlight around the outer contour, sampled from the rotating mesh.
    if (index < samples.x) {
        const device Tissue& samplePoint = tissue[index * samples.y];
        float3 view = rotate_brain(samplePoint.position, frame);
        float3 n = rotate_brain(samplePoint.normal, frame);
        float rim = 1.0 - abs(dot(n, normalize(float3(0,0,7.5) - view)));
        float weight = rim * (1.0 - samplePoint.occlusion);
        if (weight < 0.035) return {float4(2, 2, 0, 1), float2(0), float3(0)};
        float3 tint = mix(float3(0.12,0.54,1.0), float3(1.0,0.42,0.26),
                          smoothstep(-0.15, 0.6, view.y));
        float2 offset = corners[corner] * 1.75;
        view.xy += offset * 0.34;
        return {project_brain(view, frame), offset, tint * weight * 0.29};
    }
    index -= samples.x;
    float3 view = rotate_brain(clouds[index].center, frame);
    float2 offset = corners[corner] * 1.75;
    float power = clouds[index].intensity * smoothstep(-1.45, 0.8, view.z);
    view.xy += offset * clouds[index].radius;
    return {project_brain(view, frame), offset, band_color(clouds[index].band) * power * 1.35};
}

fragment float4 halo_fragment(Halo input [[stage_in]]) {
    float d2 = dot(input.offset, input.offset);
    float glow = (0.27 * exp2(-3.5 * d2) + 0.12 * exp2(-1.8 * d2));
    return float4(input.emission * glow, 1.0);
}
