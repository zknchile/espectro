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

constant float3 sun_direction = float3(-0.195, 0.100, 0.9756);
constant float3 sunlight = float3(1.0, 0.68, 0.40);

float hash_cell(float x) {
    x = fract(x * 0.1031);
    x *= x + 33.33;
    return fract(x * (x + x));
}

float horizon_noise(float x) {
    float cell = floor(x);
    float blend = smoothstep(0.0, 1.0, fract(x));
    return mix(hash_cell(cell), hash_cell(cell + 1.0), blend);
}

// Overlapping, softly outlined conifers of varying height along a distant shore.
float tree_line(float2 view, float spacing, float height, float seed, float blur) {
    float column = view.x * spacing + seed;
    float row = floor(column);
    float coverage = 0.0;
    for (int neighbor = -1; neighbor <= 1; ++neighbor) {
        float index = row + float(neighbor);
        float center = index + 0.24 + 0.52 * hash_cell(index + seed);
        float variation = hash_cell(index + seed + 32.6);
        float tree_height = height * mix(0.44, 1.0, variation);
        float position = max(view.y, 0.0) / tree_height;
        float tiers = 0.70 + 0.30 * fract(position * (3.5 + 2.0 * variation));
        float crown = (0.83 + 0.35 * variation) * saturate(1.0 - position) * tiers;
        float sides = 1.0 - smoothstep(crown - blur * spacing, crown + blur * spacing,
                                       abs(column - center));
        float top = 1.0 - smoothstep(tree_height - blur, tree_height + blur, view.y);
        coverage = max(coverage, sides * top);
    }
    return max(coverage, 1.0 - smoothstep(0.0, 0.013, view.y));
}

float3 landscape(float3 ray, float pixel_angle) {
    float2 view = ray.xy / max(ray.z, 0.30);
    float altitude = max(ray.y, 0.0);
    float daybreak = pow(max(dot(ray, sun_direction), 0.0), 13.0);
    float3 sky = mix(float3(0.76, 0.40, 0.36), float3(0.13, 0.14, 0.30),
                     smoothstep(0.0, 0.48, altitude));
    sky += sunlight * (0.28 * daybreak * exp(-5.5 * altitude));
    float cloud_altitude = view.y + 0.035 * view.x;
    float cloud = horizon_noise(view.x * 3.5 + cloud_altitude * 24.0 + 15.0);
    float streaks = horizon_noise(cloud_altitude * 67.0 + 3.0);
    float cloud_layer = smoothstep(0.09, 0.19, view.y) * (1.0 - smoothstep(0.25, 0.46, view.y));
    sky = mix(sky, float3(0.94, 0.54, 0.44),
              0.26 * cloud_layer * smoothstep(0.35, 0.82, cloud * streaks));

    float sun_distance = length(cross(ray, sun_direction));
    float sun = 1.0 - smoothstep(0.026 - pixel_angle, 0.026 + pixel_angle, sun_distance);
    sky = mix(sky + sunlight * (0.19 * exp(-14.0 * sun_distance)),
              float3(1.0, 0.90, 0.69), sun * step(0.0, ray.z));
    if (view.y > 0.16 + 2.0 * pixel_angle) return sky;

    // The gap around the sun opens to a farther shore. Mist brightens the trees at the waterline.
    float bay = smoothstep(0.13, 0.90, abs(view.x + 0.20));
    float far_height = 0.037 + 0.024 * horizon_noise(view.x * 4.0 + 6.0) + 0.016 * bay;
    float far_forest = tree_line(view, 91.0, far_height, 43.0, pixel_angle + 0.0038);
    float3 distant_trees = mix(float3(0.42, 0.30, 0.38), float3(0.68, 0.39, 0.37), 0.72 * daybreak);
    sky = mix(sky, distant_trees, 0.68 * far_forest);

    float near_height = 0.022 + bay * (0.052 + 0.064 * horizon_noise(view.x * 3.8 + 12.0));
    float near_forest = tree_line(view, 48.0, near_height, 76.0, pixel_angle + 0.0024);
    float mist = exp(-48.0 * altitude) * (0.24 + 0.54 * daybreak);
    float3 forest = mix(float3(0.145, 0.176, 0.207), float3(0.59, 0.36, 0.34), mist);
    return mix(sky, forest, near_forest * mix(0.14, 0.87, bay));
}

// The first component is height; the other two are its horizontal derivatives.
float3 swell(float2 point, float2 direction, float frequency, float phase, float amplitude) {
    float angle = frequency * dot(point, direction) + phase;
    return amplitude * float3(sin(angle), frequency * cos(angle) * direction);
}

float3 water_surface(float2 point, constant VisualParameters& p) {
    float height = 0.021 + 0.075 * p.bass;
    float3 surface = swell(point, float2(0.65, 0.76), 1.55, -1.45 * p.time, height);
    surface += swell(point, float2(-0.89, 0.45), 2.75, -1.95 * p.time, 0.50 * height);
    surface += swell(point, float2(0.20, 0.98), 4.40, -2.65 * p.time, 0.23 * height);

    float2 offset = point - float2(-0.35, 4.2);
    float distance = length(offset);
    if (distance < 14.8) {
        float2 outward = offset / max(distance, 0.08);
        for (uint i = 0; i < 5; ++i) {
            Ripple wave = p.ripples[i];
            float front = distance - wave.radius;
            if (wave.intensity <= 0.0 || abs(front) >= 1.40) continue;
            float width = front / 1.40;
            float envelope = 1.0 - width * width;
            float phase = 7.4 * front;
            float strength = 0.18 * wave.intensity * smoothstep(0.0, 0.65, distance);
            float crest = cos(phase);
            float slope = -7.4 * sin(phase) * envelope - 4.0 * width / 1.40 * crest;
            surface += strength * envelope * float3(crest * envelope, slope * outward);
        }
    }
    return surface;
}

float3 shade_lake(float2 pixel, float2 resolution, constant VisualParameters& p) {
    float2 screen = (resolution - 2.0 * pixel) / resolution.y;
    float3 ray = normalize(float3(-screen.x, screen.y - 0.30, 1.62));
    float pixel_angle = 1.5 / resolution.y;
    if (ray.y >= -0.008) return clamp(landscape(ray, pixel_angle), 0.0, 1.0);

    // Intersect the view ray with the displaced water and reflect it about the local normal.
    float3 camera = float3(0.0, 1.75, -5.2);
    float depth = -camera.y / ray.y;
    float2 point = camera.xz + depth * ray.xz;
    if (depth < 80.0) {
        float height = water_surface(point, p).x;
        depth = (height - camera.y) / ray.y;
        point = camera.xz + depth * ray.xz;
    }
    float3 water = water_surface(point, p);
    float detail = (0.013 + 0.070 * p.treble) * (1.0 - smoothstep(11.0, 32.0, depth));
    float2 grain = float2(
        sin(dot(point, float2(18.8, 9.6)) - 4.35 * p.time),
        cos(dot(point, float2(-11.0, 21.6)) - 5.15 * p.time)
    );
    float2 slope = (water.yz + grain * detail) * (1.0 - smoothstep(20.0, 100.0, depth));
    float3 normal = normalize(float3(-slope.x, 1.0, -slope.y));
    float3 reflected = reflect(ray, normal);
    reflected.y = abs(reflected.y);
    float3 reflection = landscape(reflected, pixel_angle * (1.8 + 2.8 * p.treble));
    float fresnel = 0.23 + 0.77 * pow(1.0 - saturate(dot(-ray, normal)), 4.0);
    float3 lake = mix(float3(0.019, 0.10, 0.136), reflection, 0.74 * fresnel);
    float gloss = pow(saturate(dot(sun_direction, reflected)), mix(125.0, 60.0, p.treble));
    lake += sunlight * gloss * (0.28 + 0.50 * p.treble + 0.22 * p.pulse);
    float turquoise = smoothstep(0.13, 0.85, length(slope));
    lake += float3(0.052, 0.29, 0.31) * turquoise * (0.45 + 0.45 * p.bass);
    if (depth <= 25.0) return clamp(lake, 0.0, 1.0);

    float haze = smoothstep(25.0, 145.0, depth);
    float3 horizon = landscape(normalize(float3(ray.x, 0.0, ray.z)), pixel_angle);
    return clamp(mix(lake, horizon, haze), 0.0, 1.0);
}

kernel void lake(
    texture2d<float, access::write> luma [[texture(0)]],
    texture2d<float, access::write> chroma [[texture(1)]],
    constant VisualParameters& parameters [[buffer(0)]],
    uint2 block [[thread_position_in_grid]]
) {
    float2 resolution = float2(luma.get_width(), luma.get_height());
    float2 uv_sum = float2(0.0);
    for (uint y = 0; y < 2; ++y) {
        for (uint x = 0; x < 2; ++x) {
            uint2 pixel = block * 2 + uint2(x, y);
            float3 rgb = shade_lake(float2(pixel) + 0.5, resolution, parameters);
            float l = dot(rgb, float3(0.299, 0.587, 0.114));
            luma.write(float4(l, 0.0, 0.0, 1.0), pixel);
            uv_sum += float2((rgb.b - l) / 1.772, (rgb.r - l) / 1.402);
        }
    }
    chroma.write(float4(0.5 + 0.25 * uv_sum, 0.0, 1.0), block);
}
