#include <metal_stdlib>
using namespace metal;

struct Ripple {
    float radius;
    float intensity;
};

struct VisualParameters {
    float sprayMask; // Shares the travel field in the 64-byte scene parameters.
    float time;
    float bass;
    float treble;
    float pulse;
    float displacement;
    Ripple ripples[5];
};

constant float3 silver = float3(0.86, 0.94, 1.0);
constant float3 blue = float3(0.21, 0.52, 0.98);

float bell(float x) {
    return exp(-x * x);
}

// A damped radial wave packet. Return surface elevation and its radial
// derivative together so the reflection follows the displaced geometry.
float2 packet(float offset, float width, float amplitude) {
    float x = offset / width;
    float envelope = amplitude * bell(x);
    float phase = 4.8 * x;
    return envelope * float2(cos(phase), (-2.0*x*cos(phase) - 4.8*sin(phase)) / width);
}

// Procedural studio environment shared by the pool, the emblem and the beads.
float3 studio(float3 ray, float treble) {
    float horizon = ray.y + 0.32 * ray.x + 0.09 * sin(4.0 * ray.x);
    float3 sky = mix(float3(0.045,0.068,0.14), silver, 1.0 - smoothstep(-0.32,0.16,horizon));
    sky += float3(0.51,0.64,0.87) * bell((horizon - 0.36) * 6.5);
    sky += silver * (0.58 + 0.37 * treble) * bell((horizon + 0.19) * 17.0);
    sky += blue * 0.75 * bell((ray.x - 0.78 + 0.22 * ray.y) * 12.0);
    sky += float3(1.0,0.78,0.56) * 0.84 * bell((ray.x + 0.71 + 0.24 * ray.y) * 19.0);
    sky += silver * 0.56 * bell((ray.z + 0.25) * 8.0);
    // Roll off the bright panels without clipping the shape of the reflection.
    float3 bright = max(sky - 0.68, 0.0);
    return min(sky, 0.68) + 0.32 * (1.0 - exp(-3.125 * bright));
}

// The surrounding liquid and raised membrane receive the same impacts.
// The smaller surface has a faster, tighter wave with a short decay.
float3 shade_apple(float2 pos, float pixelSize, constant VisualParameters& p,
                   texture2d<float, access::sample> logo) {
    constexpr sampler mask(coord::normalized, address::clamp_to_zero, filter::linear);
    float2 q = pos * float2(1.0, 1.08);
    float r = max(length(q), 0.0001);
    float2 axis = q / r;
    float2 pool = 0.0, inside = 0.0;
    for (uint i = 0; i < 5; ++i) {
        Ripple wave = p.ripples[i];
        if (wave.intensity <= 0.0) continue;
        float front = r - wave.radius;
        if (abs(front) < 0.22)
            pool += packet(front, 0.046 + 0.042 * wave.radius, 0.007 * wave.intensity);
        float distance = wave.radius - 0.218;
        float offset = r - distance * 0.82;
        if (abs(offset) < 0.24)
            inside += packet(offset, 0.105, 0.0033 * wave.intensity * exp(-2.5 * distance));
    }
    float2 radial = axis * float2(1.0, 1.08);
    float3 n = normalize(float3(-pool.y * radial, 1.0));
    float3 reflection = studio(reflect(float3(0,0,-1), n), p.treble);
    float3 light = mix(float3(0.43,0.35,0.85), blue, 0.5 - 0.5 * axis.x);
    float3 water = light * (0.09 + 0.16 * p.bass) * bell((r - 0.29)*6.0);
    water += (0.37 * light + reflection) * saturate(abs(pool.y) * 1.75 + abs(pool.x)*18.0);
    water *= 1.0 - smoothstep(0.68, 1.04, r);

    float zoom = 0.67 + 0.135 * p.displacement;
    float2 point = pos / zoom;
    if (max(abs(point.x), abs(point.y)) > 0.58) return water;
    float flex = p.displacement * exp(-4.5 * dot(point,point));
    float2 uv = 0.5 + point * (1.0 - float2(0.15, 0.27) * flex) - radial * inside.x * 1.8;
    float height = logo.sample(mask, uv).r;
    if (height == 0.0) return water;
    float2 dx = float2(0.004, 0);
    float2 gradient = float2(
        logo.sample(mask, uv + dx).r - logo.sample(mask, uv - dx).r,
        logo.sample(mask, uv + dx.yx).r - logo.sample(mask, uv - dx.yx).r);
    // The normal is the gradient of the domed face plus the radial wave.
    float2 tilt = point * (0.62 + 0.92 * flex) - 2.8 * gradient
                - radial * inside.y * smoothstep(0.0, 0.035, r);
    // A tighter dome gives the detached leaf its own moving highlight.
    float leaf = 1.0 - smoothstep(0.246, 0.29, uv.y);
    tilt += leaf * (float2(0.0, 0.19) + 1.6 * (uv - float2(0.59, 0.18)));
    float3 normal = normalize(float3(tilt, 1.0));
    float3 metal = studio(reflect(float3(0,0,-1), normal), p.treble);
    metal *= 0.95 + 0.05 * normal.z;
    float fresnel = pow(1.0 - normal.z, 3.0);
    metal = 0.11 * silver + 0.89 * metal + fresnel * blue;
    metal += silver * (0.29 + 0.17 * p.pulse) * bell((height - 0.56) * 12.0);
    float aa = clamp(10.0 * pixelSize / zoom, 0.01, 0.35);
    float coverage = smoothstep(0.5 - aa, 0.5 + aa, height);
    return mix(water + blue * height * 0.38, metal, coverage);
}

constant uint perImpact = 12;
constant uint dropCount = 5 * perImpact;

// Orthographic ballistic motion. The vertical height reaches zero again
// at landing. A capillary ring expands from that fixed contact point.
struct Drop {
    float2 center;
    float2 root;
    float height;
    float radius;
    float landed;
    float phase;
};

Drop launch(uint id, constant VisualParameters& p, texture2d<float, access::sample> logo) {
    uint slot = id / perImpact;
    if ((uint(p.sprayMask) & (1u << slot)) == 0) return Drop{};
    float age = (p.ripples[slot].radius - 0.218) * (0.95 / 0.82);
    float seed = fract(0.618034 * float(id + 1));
    float variation = fract(31.73 * seed * seed);
    if (variation < 0.19) return Drop{};
    float delay = 0.028 + 0.067 * variation;
    float t = age - delay;
    float duration = 0.265 + 0.24 * fract(seed * 7.2);
    if (t <= 0.0 || t >= duration + 0.25) return Drop{};
    float angle = float(id % perImpact) * 0.523599 + float(slot) * 0.87 + variation * 0.66;
    float2 direction = float2(cos(angle), sin(angle));
    float flight = min(t, duration);
    float z = 2.2 * flight * (duration - flight);
    // Find the body contour along each launch direction. Keep the launch
    // scale fixed so later beats cannot drag an airborne bead back.
    constexpr sampler mask(coord::normalized, address::clamp_to_zero, filter::linear);
    float2 centerUV = float2(0.5, 0.565);
    float low = 0.0, high = 0.55;
    for (int i = 0; i < 7; ++i) {
        float mid = 0.5 * (low + high);
        if (logo.sample(mask, centerUV + direction * mid).r > 0.5) low = mid;
        else high = mid;
    }
    // Anchor the neck to the flexing contour until pinch-off. The bead
    // retains its own trajectory when the membrane recoils.
    float2 contour = centerUV - 0.5 + direction * low;
    float stretch = p.displacement * exp(-4.5 * dot(contour, contour));
    float2 root = contour * (0.67 + 0.135 * p.displacement)
                / (1.0 - float2(0.15, 0.27) * stretch);
    float size = 0.005 + 0.013 * seed * seed;
    float breakTime = 0.085 + 3.0 * size;
    float phase = t / breakTime;
    float2 velocity = direction * (0.29 + 0.56 * fract(13.1 * variation));
    // Ease tangential speed to zero as the meniscus catches the drop.
    // The cubic preserves the landing point and begins with the flight speed.
    float contact = saturate(1.0 + (t - duration) / 0.070);
    float drift = flight + 0.070 * contact * contact * (1.0 - contact);
    float2 center = contour * 0.745 + drift * velocity;
    center.y -= 0.46 * z;
    center = mix(root, center, smoothstep(0.0, 0.94, phase));
    float radius = size * smoothstep(0.0, 0.36, phase);
    return Drop{center, root, z, radius, t - duration, phase};
}

// Blend a stretched bead and a tapered liquid bridge in the same distance
// field. A thinning waist pinches through, then both ends retract.
float3 suspended(float3 color, float2 pos, float px, Drop drop, float treble, thread float& nearest) {
    float2 d = pos - drop.center;
    float radius = drop.radius * (1.0 + 2.3 * drop.height);
    float2 reflected = d - float2(0, 0.92 * drop.height);
    float blur = radius + 0.12 * drop.height;
    float shine = bell(length(reflected) / blur);
    color += 0.39 * silver * shine * radius / blur * smoothstep(0.0, 0.6, drop.phase);

    float2 segment = drop.center - drop.root;
    float span = max(length(segment), 0.00001);
    float2 axis = span > 0.00001 ? segment / span : float2(1,0);
    float2 across = float2(-axis.y, axis.x);
    float pinch = smoothstep(0.54, 1.0, drop.phase);
    float recoil = smoothstep(1.0, 1.32, drop.phase);
    float elongation = 1.0 + 0.36 * (1.0 - recoil);
    float2 scale = float2(1.0 / elongation, sqrt(elongation));
    float2 local = float2(dot(d, axis), dot(d, across));
    float2 q = local * scale;
    float dist = length(q) - radius;
    float2 slope = q * scale / radius;
    if (drop.phase < 1.32 && span > px) {
        float u = saturate(1.0 + local.x / span);
        float waist = 2.0 * u - 1.0;
        float base = mix(1.15, 0.65, u);
        float width = radius * (base * (0.54 + 0.62 * waist * waist)
                               - 0.51 * pinch - 1.25 * recoil);
        float2 delta = local + float2((1.0-u) * span, 0);
        float neck = length(delta) - width;
        float blend = 0.44 * radius;
        float h = saturate(0.5 + 0.5 * (dist - neck) / blend);
        dist = mix(dist, neck, h) - blend * h * (1.0-h);
        float2 neckSlope = delta / max(width, px);
        neckSlope.x -= 2.48 * waist * base * radius / span;
        slope = mix(slope, neckSlope, h);
    }
    if (dist > px) return color;
    float2 tilt = axis * slope.x + across * slope.y;
    float3 normal = normalize(float3(tilt, sqrt(saturate(1.0 - dot(slope,slope)))));
    float3 metal = studio(reflect(float3(0,0,-1), normal), treble);
    metal += silver * (0.16 + 0.56 * pow(1.0 - normal.z, 3.0));
    float cover = (1.0 - smoothstep(-px, px, dist)) * smoothstep(0.0, px, radius);
    float attachment = smoothstep(-0.62 * radius, 0.52 * radius, span + local.x);
    cover *= mix(attachment, 1.0, recoil);
    if (cover > 0.5) nearest = drop.height;
    return mix(color, metal, cover);
}

// After contact the dome spreads into a low meniscus. A damped depression
// rebounds once as the displaced liquid travels outwards.
float3 coalesce(float3 color, float2 d, float px, Drop drop, float treble) {
    float t = drop.landed;
    float r = length(d);
    float collapse = smoothstep(0.0, 0.115, t);
    color += 0.39 * silver * bell(r / drop.radius) * (1.0 - collapse);
    float spread = drop.radius * (1.0 + 1.45 * collapse);
    float u = r / spread;
    float2 axis = d / max(r, 0.00001);
    float front = r - (0.032 + 2.6 * drop.radius) * (1.0 - bell(9.0 * t));
    float fade = (1.0 - smoothstep(0.035, 0.25, t)) * smoothstep(0.0, 0.035, t);
    float2 wave = packet(front, 0.009 + px + 0.028*t, 0.078 * drop.radius * fade);
    float dimple = -0.68 * sin(47.0 * t) * bell((t - 0.09) * 17.0) * u * bell(u)
                 * (1.0 - smoothstep(0.16, 0.25, t));
    float3 normal = normalize(float3(axis * (dimple - wave.y), 1.0));
    float3 light = studio(reflect(float3(0,0,-1), normal), treble);
    color += (0.38 * blue + light) * (abs(wave.y) + abs(dimple));
    if (collapse >= 1.0 || r > spread + px) return color;
    float3 cap = normalize(float3(d / spread * (1.0 - collapse),
                                 sqrt(saturate(1.0-u*u)) + collapse));
    float3 metal = studio(reflect(float3(0,0,-1), cap), treble);
    metal += silver * (0.16 + 0.56 * pow(1.0 - cap.z, 3.0));
    float edge = px + 0.42 * spread * collapse;
    return mix(color, metal, (1.0 - collapse) * (1.0 - smoothstep(spread-edge, spread+edge, r)));
}

float3 beads(float3 color, float2 pos, float px, threadgroup const Drop* drops,
             uint count, float treble) {
    float nearest = -1.0;
    for (uint i = 0; i < count; ++i) {
        Drop drop = drops[i];
        if (drop.landed >= 0.0) {
            if (nearest < 0.0)
                color = coalesce(color, pos - drop.center, px, drop, treble);
        } else if (drop.height >= nearest) {
            color = suspended(color, pos, px, drop, treble, nearest);
        }
    }
    return color;
}

kernel void apple_tribute(
    texture2d<float, access::write> luma [[texture(0)]],
    texture2d<float, access::write> chroma [[texture(1)]],
    texture2d<float, access::sample> logo [[texture(2)]],
    constant VisualParameters& parameters [[buffer(0)]],
    uint2 block [[thread_position_in_grid]],
    uint2 local [[thread_position_in_threadgroup]],
    uint index [[thread_index_in_threadgroup]],
    uint2 groupSize [[threads_per_threadgroup]]
) {
    float2 resolution = float2(luma.get_width(), luma.get_height());
    float px = 1.0 / min(resolution.x, resolution.y);
    // Each thread writes a 2x2 block. Keep a compact, stable list for
    // this tile, including the stretched root and the reflected bead.
    threadgroup Drop drops[dropCount];
    threadgroup uint count;
    float2 tile = (float2((block - local) * 2 + groupSize) - 0.5 * resolution) * px;
    float2 extent = float2(groupSize) * px;
    for (uint i = index; i < dropCount; i += groupSize.x * groupSize.y) {
        Drop drop = launch(i, parameters, logo);
        if (drop.radius > 0.0) {
            float2 a = drop.center;
            float2 b = a;
            float margin = 0.11;
            if (drop.landed < 0.0) {
                b.y += 0.92 * drop.height;
                if (drop.phase < 1.32) {
                    a = min(a, drop.root);
                    b = max(b, drop.root);
                }
                margin = 3.5 * (drop.radius * (1.0 + 2.3 * drop.height)
                              + 0.12 * drop.height) + px;
            }
            if (any(tile + extent < a - margin) || any(tile - extent > b + margin))
                drop.radius = 0.0;
        }
        drops[i] = drop;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (index == 0) {
        uint active = 0;
        for (uint i = 0; i < dropCount; ++i) {
            if (drops[i].radius > 0.0) drops[active++] = drops[i];
        }
        count = active;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float2 uv = 0.0;
    for (uint y = 0; y < 2; ++y) {
        for (uint x = 0; x < 2; ++x) {
            uint2 pixel = block * 2 + uint2(x, y);
            float2 pos = (float2(pixel) + 0.5 - 0.5 * resolution) * px;
            float3 base = shade_apple(pos, px, parameters, logo);
            float3 rgb = saturate(beads(base, pos, px, drops, count, parameters.treble));
            float l = dot(rgb, float3(0.299, 0.587, 0.114));
            luma.write(float4(l, 0.0, 0.0, 1.0), pixel);
            uv += float2((rgb.b - l) / 1.772, (rgb.r - l) / 1.402);
        }
    }
    chroma.write(float4(0.5 + 0.25 * uv, 0, 1), block);
}
