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

// Filter thin seams and luminous strips at the projected pixel footprint.
float strip(float distance, float width, float aa) {
    return saturate(width / aa) * (1.0 - smoothstep(max(0.0, width - aa), width + aa, abs(distance)));
}

// The path closes at the same 120-unit seam as Rust's travel accumulator.
float2 centerline(float z) {
    float t = z * (tau / 120.0);
    return float2(5.8 * sin(2.0 * t - 0.8) + 2.1 * sin(t),
                  2.1 * sin(3.0 * t + 0.35) + 1.5 * cos(t));
}

float shaftRadius(float2 v) {
    float2 a = abs(v);
    float m = max(a.x, a.y);
    return max(m, 0.8660254 * m + 0.5 * min(a.x, a.y));
}

// Each half-lap has a flared hall, an observation gallery and a closed shaft.
// Breakpoints lie on the four-unit marching planes.
float hall(float z) {
    return saturate((14.0 - abs(fmod(z, 60.0) - 22.0)) / 8.0);
}

float hashCell(float2 cell) {
    float3 h = fract(cell.xyx * float3(0.1031, 0.11369, 0.13787));
    h += dot(h, h.yzx + 19.19);
    return fract((h.x + h.y) * h.z);
}

float noise2(float2 uv) {
    float2 cell = floor(uv);
    float2 f = fract(uv);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hashCell(cell), hashCell(cell + float2(1,0)), f.x),
               mix(hashCell(cell + float2(0,1)), hashCell(cell + 1.0), f.x), f.y);
}

// Evaluate the exterior in world directions so it stays still as the camera banks.
float3 universe(float2 ray, float px) {
    float2 uv = ray * 3.1;
    float clouds = 0.55 * noise2(uv) + 0.26 * noise2(uv * 2.7)
                 + 0.13 * noise2(uv * 7.1) + 0.06 * noise2(uv * 19.3);
    float band = ray.y + 0.38 * ray.x + 0.22 + 0.85 * (clouds - 0.5);
    float3 nebula = mix(float3(0.08, 0.38, 0.96), float3(0.96, 0.23, 0.62), clouds);
    float3 sky = float3(0.006, 0.01, 0.045) + nebula * clouds *
        (0.12 + 1.12 * exp(-4.0 * abs(band)) + 0.47 * exp(-19.0 * abs(band)));
    for (int i = 0; i < 2; ++i) {
        float scale = i == 0 ? 11.0 : 25.0;
        float2 grid = ray * scale;
        float2 cell = floor(grid);
        float h = hashCell(cell);
        float2 offset = fract(grid) - 0.15 - 0.7 * float2(h, hashCell(cell + 43.0));
        float size = max(0.0018, px * 0.56) * scale;
        float d = dot(offset, offset) / (size * size);
        sky += (0.045 + h * h * h) * (i == 0 ? 1.0 : 0.62) * (exp2(-d) + 0.1 * exp2(-0.075 * d));
    }
    // Banded gas giant with a sunlit crescent and atmospheric scattering.
    float2 q = (ray - float2(0.70, -0.31)) / 0.44;
    float r = length(q);
    float3 n = float3(q, sqrt(saturate(1.0 - r * r)));
    float light = saturate(dot(n, float3(-0.86, -0.46, 0.21)));
    float latitude = q.y + 0.27 * q.x + 0.18 * n.z + 0.045 * clouds;
    float stripes = noise2(float2(q.x, latitude * 17.0)) + 0.11 * sin(latitude * 170.0);
    float3 planet = mix(float3(0.32, 0.14, 0.48), float3(1.0, 0.71, 0.45), stripes);
    planet = float3(0.022, 0.017, 0.083) + planet * light;
    float3 rim = float3(0.44, 0.66, 1.0) * (0.18 + light);
    return mix(planet, sky, smoothstep(1.0 - px * 2.0, 1.0 + px * 2.0, r))
        + rim * (exp(-58.0 * abs(r - 1.0)) + 0.28 * exp(-8.0 * abs(r - 1.0)));
}

// A stationary lattice of dust in each cross section. Each cell owns one
// drifting mote, so an advancing camera produces parallax without a buffer.
float3 dust(float2 xy, float plane, float depth, float pixel, constant VisualParameters& p) {
    float2 uv = xy * 0.85;
    float3 seed = fract(float3(floor(uv), plane) * float3(0.1031, 0.11369, 0.13787));
    seed += dot(seed, seed.yzx + 19.19);
    float3 rnd = fract((seed.xxy + seed.yzz) * seed.zyx);
    float2 drift = 0.075 * sin(p.time * float2(2.0, 3.0) + rnd.yx * tau);
    float2 offset = fract(uv) - (0.21 + 0.58 * rnd.xy + drift);
    float size = 0.008 + 0.024 * rnd.z * rnd.z;
    float blur = max(size, pixel * depth * 0.52);
    float d = dot(offset, offset) / (blur * blur);
    float light = (exp2(-d) + 0.22 * exp2(-0.09 * d)) * size / blur;
    float fade = smoothstep(0.8, 3.5, depth) * (1.0 - smoothstep(14.0, 25.0, depth));
    return mix(float3(0.35, 0.87, 1.0), float3(1.0, 0.78, 0.53), rnd.x)
        * light * fade * (0.94 + 0.68 * p.treble);
}

// A world-fixed orbital dock seen only through the gallery glazing.
// Intersect the wheel's tilted plane, keeping its spin independent of camera roll.
float3 orbitalDock(float3 sky, float2 ray, float2 eye, float travel, float time,
                   float px, float gallery) {
    bool second = gallery >= 60.0;
    float3 hub = float3(second ? -31.0 : -35.0, second ? -8.0 : 5.0, gallery + 64.0);
    float3 offset = hub - float3(eye, travel);
    float3 dir = float3(ray, 1.0);
    float3 axis = normalize(float3(0.46, second ? -0.38 : 0.38, 1.0));
    float3 normal = normalize(float3(-0.24, 0.12, 1.0));
    float depth = dot(offset, normal) / max(dot(dir, normal), 0.01);
    float3 delta = dir * depth - offset;
    float3 across = normalize(cross(float3(0,1,0), normal));
    float3 up = cross(normal, across);
    float2 uv = float2(dot(delta, across), dot(delta, up)) / 8.0;
    float r = length(uv);
    if (r > 1.65) return sky;
    float aa = max(0.003, px * depth / 8.0);
    float a = atan2(uv.y, uv.x) + (second ? -time : time);
    float3 neon = second ? float3(1.0, 0.47, 0.12) : float3(0.17, 0.92, 1.0);
    float3 hull = mix(float3(0.08, 0.10, 0.19), float3(0.78, 0.82, 0.94),
                      saturate(0.46 - 0.48 * uv.y + 0.21 * uv.x));
    float spoke = abs(sin(4.0 * a)) * r * 0.25;
    float truss = strip(spoke, 0.032, aa) * (1.0 - smoothstep(0.9, 0.96, r));
    float3 color = mix(sky, hull * 0.7 + neon * strip(spoke, 0.009, aa), truss);
    float band = min(abs(r - 0.95), abs(r - 0.68) * 1.7);
    float windows = smoothstep(-0.6, 0.0, sin(64.0 * a));
    float3 rim = hull * (0.45 + 0.5 * cos(24.0 * band)) + neon *
        (strip(band, 0.026, aa) * windows + strip(band - 0.082, 0.01, aa));
    color = mix(color, rim, strip(band, 0.11, aa));
    color += neon * 0.27 * exp(-15.0 * band);
    // Central service spine and two banks of photovoltaic panels.
    float2 pole = normalize(axis.xy);
    float2 q = abs(float2(dot(uv, pole), dot(uv, float2(-pole.y, pole.x))));
    float mast = strip(q.y, 0.042, aa) * strip(q.x, 1.47, aa);
    color = mix(color, hull + neon * strip(q.y, 0.013, aa), mast);
    float panel = strip(q.x - 1.23, 0.13, aa) * strip(q.y - 0.32, 0.24, aa);
    float grid = max(strip(fract(q.y * 13.0) - 0.5, 0.06, aa * 13.0),
                     strip(fract(q.x * 12.0) - 0.5, 0.06, aa * 12.0));
    color = mix(color, float3(0.11, 0.19, 0.50) + grid * 0.37, panel);
    color = mix(color, hull + neon * strip(r - 0.16, 0.02, aa), strip(r, 0.24, aa));
    return color + neon * (exp(-8.0 * r) + exp(-36.0 * length(q - float2(1.46, 0))));
}

enum Part { Fuselage, Canopy, Wing, Pod, Fin, Collar, Burner };

// Measure the signed distance to the projected silhouette in world units.
// Working at closest approach avoids cancellation for thin, distant fins.
void hullPart(Part part, float3 origin, float3 direction, float3 radii, float3 paint,
              float footprint, thread float &nearest, thread float4 &body) {
    float3 o = origin / radii;
    float3 d = direction / radii;
    float invA = 1.0 / dot(d,d);
    float center = -dot(o,d) * invA;
    float3 q = o + center * d;
    float disc = 1.0 - dot(q,q);
    if (disc < -2.0) return;
    float t = center - sqrt(max(0.0, disc) * invA);
    if (t <= 0.0 || t >= nearest) return;
    float width = clamp(1.5 * footprint * length(q / radii), 0.0001, 1.9);
    float coverage = smoothstep(-width, width, disc);
    if (coverage <= 0.0) return;
    nearest = t;
    float3 n = normalize((o + d*t) / radii);
    float key = saturate(dot(n, float3(-0.4,-0.8,-0.44)));
    float rim = pow(1.0 - saturate(-dot(n, normalize(direction))), 3.0);
    float3 local = o + d * t;
    float specular = pow(saturate(dot(reflect(normalize(direction), n),
                                       float3(-0.4,-0.8,-0.44))), 20.0);
    float3 trim = float3(0.055, 0.09, 0.16);
    // Grazing rays cover a wider span of the surface. Filter markings in
    // part-local coordinates so subpixel stripes fade instead of flickering.
    float incidence = max(0.24, abs(dot(n, normalize(direction))));
    float3 aa = 0.68 * footprint / (radii * incidence);
    float3 lamps = 0.0;
    if (part == Fuselage) {
        float band = abs(local.z + 0.44);
        float seam = max(strip(local.y, 0.095, aa.y), strip(band, 0.055, aa.z));
        seam = max(seam, strip(band - 0.13, 0.018, aa.z));
        float intake = strip(local.z + 0.125, 0.205, aa.z) * strip(local.y, 0.42, aa.y);
        float slats = 0.5 + 0.5 * cos(54.0 * local.z) * saturate(1.0 - aa.z * 17.2);
        paint *= 1.0 - 0.78 * intake * slats;
        float aft = 1.0 - smoothstep(-0.79 - aa.z, -0.79 + aa.z, local.z);
        paint = mix(paint, trim, max(seam, aft));
        lamps = float3(0.1,0.72,1.0) * strip(local.z + 0.83, 0.023, aa.z);
    } else if (part == Canopy) {
        float frame = max(strip(local.z + 0.3, 0.055, aa.z), strip(local.x, 0.028, aa.x));
        paint += float3(0.15,0.35,0.55) * pow(saturate(-n.y), 5.0);
        paint = mix(paint, trim, frame);
    } else if (part == Wing) {
        float tip = smoothstep(0.82 - aa.x, 0.82 + aa.x, abs(local.x));
        float aft = 1.0 - smoothstep(-0.4 - aa.z, -0.4 + aa.z, local.z);
        paint = mix(paint, trim, max(max(tip, aft), strip(local.z - 0.18, 0.045, aa.z)));
        lamps = (local.x > 0 ? float3(0,1,0.75) : float3(1,0.08,0.03))
              * smoothstep(0.94 - aa.x, 0.94 + aa.x, abs(local.x));
    } else if (part == Pod) {
        float aft = 1.0 - smoothstep(-0.28 - aa.z, -0.28 + aa.z, local.z);
        paint = mix(paint, trim, max(aft, strip(local.z - 0.5, 0.1, aa.z)));
    } else if (part == Collar) {
        float ribs = cos(12.0 * atan2(local.y,local.x));
        paint *= 0.69 - 0.31 * ribs * saturate(1.0 - 3.82 * aa.x);
    }
    float3 color = lamps + paint * (0.32 + 0.73 * key) + float3(0.27, 0.54, 0.92) * rim + 0.7 * specular;
    body = mix(body, float4(color, 1.0), coverage);
}

// Closest approach between the viewing ray and a finite jet along local -Z.
// Clip at the hull so an approaching ship hides its own exhaust.
float3 jet(float3 nozzle, float3 d, float limit, float3 fuel, float lengthZ, float time) {
    float t = -dot(nozzle.xy, d.xy) / max(dot(d.xy,d.xy), 0.00001);
    float s = clamp(-nozzle.z - d.z * t, 0.0, lengthZ);
    nozzle.z += s;
    t = clamp(-dot(nozzle,d) / dot(d,d), 0.0, limit);
    float3 v = nozzle + t * d;
    float progress = s / lengthZ;
    float width = 0.095 + 0.075 * progress;
    float r2 = dot(v,v) / (width * width);
    float diamonds = 0.86 + 0.14 * cos(21.0 * s - 24.0 * time);
    float3 core = mix(fuel, float3(0.91,0.98,1.0), 0.8 * exp(-2.8 * s));
    return (1.0 - progress) * (1.25 * core * exp(-r2) * diamonds
                               + 0.38 * fuel * exp(-0.13 * r2));
}

void courier(float3 o, float3 d, float3 paint, float3 engine, float opacity,
             float thrust, float time, float footprint, thread float &nearest, thread float4 &color) {
    float t = nearest;
    // Most rays in the long plume volume miss the much smaller vehicle.
    float3 closest = o + d * clamp(-dot(o,d) / dot(d,d), 0.0, nearest);
    if (dot(closest, closest) < 1.21) {
        float4 body = 0.0;
        hullPart(Fuselage, o, d, float3(0.32,0.22,0.86), paint, footprint, t, body);
        hullPart(Canopy, o - float3(0,-0.15,0.13), d, float3(0.22,0.15,0.43),
                 float3(0.05,0.32,0.52), footprint, t, body);
        hullPart(Wing, o + float3(0,0,0.15), d, float3(0.94,0.068,0.33), paint, footprint, t, body);
        for (int side = -1; side <= 1; side += 2) {
            float3 pod = o - float3(0.65 * side, 0, -0.22);
            hullPart(Pod, pod, d, float3(0.13,0.14,0.45), paint, footprint, t, body);
            // Swept stabilizers and titanium collars around the twin nozzles.
            float3 fin = pod + float3(0,0.17,0.19);
            fin.x += side * 0.42 * fin.y;
            fin.z -= 0.64 * fin.y;
            float3 fd = d + float3(side * 0.42, 0, -0.64) * d.y;
            hullPart(Fin, fin, fd, float3(0.034,0.22,0.135), paint, footprint, t, body);
            hullPart(Collar, pod + float3(0,0,0.34), d, float3(0.15,0.15,0.119),
                     float3(0.26,0.32,0.44), footprint, t, body);
            hullPart(Burner, pod + float3(0,0,0.46), d, float3(0.094,0.094,0.105), engine * 2.2, footprint, t, body);
        }
        if (t < nearest) {
            color = color * (1.0 - opacity * body.a) + opacity * body;
            nearest = t;
        }
    }
    for (int side = -1; side <= 1; side += 2) {
        float3 nozzle = o - float3(0.65 * side, 0, -0.73);
        color.rgb += opacity * thrust * jet(nozzle, d, t, engine, 1.45 + thrust, time);
    }
}

// A lane has the same pose for every ray in a frame.
struct Flight {
    float3 origin;
    float3x3 basis;
    float3 engine;
    float opacity;
};

Flight flight(int lane, constant VisualParameters& p) {
    float2 eye = centerline(p.travel);
    float signZ = lane == 1 ? -1.0 : 1.0;
    float cycles = lane == 0 ? 2.0 : (lane == 1 ? -3.0 : 5.0);
    float depth = 24.0 * fract((11.5 + 5.0 * lane - p.travel) / 24.0
                               + cycles * p.time / tau) - 1.5;
    float z = p.travel + depth;
    float orbit = 0.34 + lane * tau / 3.0 + 0.18 * sin(p.time * 2.0 + lane);
    float2 pos = centerline(z) + 2.65 * float2(cos(orbit), sin(orbit));
    float3 origin = float3(eye - pos, -depth);
    float3 engine = lane == 2 ? float3(1.0,0.28,0.07) : float3(0.05,0.83,1.0);
    float opacity = smoothstep(0.2, 1.4, depth) * (1.0 - smoothstep(17.0, 22.5, depth));
    float2 slope = (centerline(z + 1.0) - centerline(z - 1.0)) * 0.5;
    float3 forward = normalize(float3(slope, 1.0)) * signZ;
    float3 right = normalize(cross(float3(0,1,0), forward));
    float3 down = cross(forward, right);
    float bank = 0.34 * sin(p.time * 3.0 + lane);
    right = right * cos(bank) + down * sin(bank);
    float3x3 basis = float3x3(right, cross(forward, right), forward);
    return Flight{origin, basis, engine, opacity};
}

float3 traffic(float3 background, float3 motes, float2 ray, float wall,
               float3 normal, float polish, float px, constant VisualParameters& p, threadgroup const Flight* flights) {
    float nearest = wall;
    float3 dir = float3(ray, 1.0);
    float3 view = normalize(dir);
    float3 bounce = reflect(view, normal);
    float grazing = 1.0 - saturate(dot(view, normal));
    float roughness = mix(0.024, 0.005, polish);
    polish *= 0.85 + 0.4 * grazing * grazing;
    float4 direct = 0.0, mirror = 0.0;
    float3 spill = 0.0;
    float reflectedDepth = 12.0;
    float thrust = 0.83 + 0.46 * p.treble + 0.32 * p.pulse;
    // Five craft per lane. Integer spacings per clock cycle keep both seams continuous.
    for (int lane = 0; lane < 3; ++lane) {
        threadgroup const Flight& ship = flights[lane];
        float3 origin = ship.origin;
        float depth = -origin.z;
        if (depth < 0.2) continue;
        float3 surface = origin + dir * wall;
        float3 forward = ship.basis[2];
        float3 engine = ship.engine;
        float opacity = ship.opacity;
        float3 lamp = surface + 1.08 * forward;
        float distance2 = dot(lamp,lamp);
        float facing = saturate(dot(normal, lamp) * rsqrt(max(0.01, distance2)));
        spill += engine * opacity * thrust * facing * (0.35 + 0.65 * polish)
               * (4.2 / (2.0 + distance2)) * exp(-0.045 * distance2);

        // Reject both rays outside the volume enclosing the hull and jet.
        float3 center = origin + 1.47 * forward;
        float3 delta = center + dir * clamp(-dot(center,dir) / dot(dir,dir), 0.0, wall);
        float3 reflected = surface + 1.47 * forward;
        float3 gap = reflected + bounce * clamp(-dot(reflected,bounce), 0.0, reflectedDepth);
        float proximity = 1.0 - smoothstep(2.5, 6.8, length(surface));
        float shine = proximity * smoothstep(0.2, 0.84, facing);
        bool visible = dot(delta,delta) < 7.84;
        bool mirrored = polish * shine > 0.015 && dot(gap,gap) < 7.84;
        if (!visible && !mirrored) continue;
        float3x3 basis = ship.basis;
        float3 paint = lane == 0 ? float3(1.0,0.49,0.08) : float3(0.81,0.88,1.0);
        if (visible)
            courier(origin * basis, dir * basis, paint, engine, opacity, thrust, p.time, px * depth, nearest, direct);
        if (mirrored) {
            float footprint = px * wall + (px + roughness) * length(surface);
            courier(surface * basis, bounce * basis, paint, engine, opacity * shine,
                    thrust, p.time, footprint, reflectedDepth, mirror);
        }
    }
    float3 wallColor = background * (1.0 - 0.38 * polish * mirror.a)
                     + motes + spill + mirror.rgb * polish * 0.56;
    return direct.rgb + (1.0 - direct.a) * wallColor;
}

float3 shade_tunnel(float2 position, float2 resolution, constant VisualParameters& p,
                    threadgroup const Flight* flights, threadgroup const float2* centers) {
    float px = 2.0 / resolution.y;
    float2 screen = (2.0 * position - resolution) / resolution.y;
    float2 eye = centerline(p.travel);
    float2 ahead = centerline(p.travel + 10.0);
    float2 aim = (ahead - eye) * 0.1;
    float bend = centerline(p.travel + 20.0).x - 2.0 * ahead.x + eye.x;
    float roll = 0.042 * bend + 0.035 * sin(p.time);
    float2 axis = float2(cos(roll), sin(roll));
    float2 ray = aim + screen.x * axis + screen.y * float2(-axis.y, axis.x);
    float base = 4.5 + 0.65 * p.bass;

    // March through world-space sections, stopping at the first wall.
    float3 motes = 0.0;
    float plane = floor(p.travel * 0.25) + 1.0;
    float nearZ = 0.0, farZ = 0.0, lo = -base - 8.0 * hall(p.travel), hi = 0.0;
    float4 gates = 0.0;
    float gateDepth = 100.0;
    for (int i = 0; i < 16; ++i, plane += 1.0) {
        farZ = plane * 4.0 - p.travel;
        float2 q = eye + ray * farZ - centers[i];
        hi = shaftRadius(q) - base - 8.0 * hall(plane * 4.0);
        if (hi >= 0.0) break;
        // Composite suspended navigation rings from front to back.
        float station = fmod(plane, 15.0);
        if (station == 5.0 || station == 7.0) {
            float d = length(q) - 5.9;
            float aa = px * farZ;
            float body = strip(d, 0.24, aa);
            if (body > 0.5) gateDepth = min(gateDepth, farZ);
            float ticks = smoothstep(0.1, 0.45, cos(24.0 * atan2(q.y, q.x) + p.time));
            float beam = strip(d + 0.16, 0.052, aa) + ticks * strip(d - 0.09, 0.06, aa);
            float3 beacon = fmod(plane, 30.0) < 15.0 ? float3(1.0, 0.54, 0.16)
                                                     : float3(0.22, 1.0, 0.77);
            float3 ring = float3(0.076, 0.052, 0.12) * body + beacon *
                (beam * (1.1 + p.pulse) + 0.41 * exp(-4.0 * abs(d)));
            float visibility = 1.0 - smoothstep(15.0, 34.0, farZ);
            gates += (1.0 - gates.a) * visibility * float4(ring, body);
        }
        if (farZ < 25.0) {
            float clearance = smoothstep(0.0, 0.65, -hi);
            motes += clearance * dust(q, fmod(plane, 30.0), farZ, px, p);
        }
        nearZ = farZ;
        lo = hi;
    }
    // Refine the bracket before evaluating seams and narrow light strips.
    float depth = farZ;
    float2 hit = float2(0.0);
    for (int step = 0; step < 5; ++step) {
        depth = mix(nearZ, farZ, saturate(-lo / max(hi - lo, 0.0001)));
        hit = eye + ray * depth - centerline(p.travel + depth);
        float dist = shaftRadius(hit) - base - 8.0 * hall(p.travel + depth);
        if (abs(dist) < 0.00005) break;
        if (dist < 0.0) { nearZ = depth; lo = dist; }
        else { farZ = depth; hi = dist; }
    }
    float angle = atan2(hit.y, hit.x);
    float sector = angle * (12.0 / tau);
    float face = floor(sector + 0.5);
    float local = (sector - face) * (tau / 12.0);
    float u = abs(tan(local)) * 3.73205;
    float z = depth + p.travel;
    float room = hall(z);
    float radius = base + 8.0 * room;
    float section = fmod(z, 60.0);
    float pixel = px * depth / radius;
    float du = 3.8 * pixel;
    // Project the pixel footprint onto the wall, including the local slope.
    float pathAngle = z * (tau / 120.0);
    float2 tangent = (tau / 120.0) * float2(
        11.6 * cos(2.0 * pathAngle - 0.8) + 2.1 * cos(pathAngle),
        6.3 * cos(3.0 * pathAngle + 0.35) - 1.5 * sin(pathAngle));
    float2 normal = float2(cos(face * tau / 12.0), sin(face * tau / 12.0));
    float incidence = max(0.055, dot(normal, ray - tangent) - 8.0 * (hall(z + 0.5) - hall(z - 0.5)));
    float dz = depth * px / incidence;
    float detail = 1.0 - smoothstep(0.35, 3.6, dz);
    float phase = face * (tau / 12.0);
    float3 ice = float3(0.08, 0.83, 1.0);
    float3 violet = float3(0.57, 0.22, 1.0);
    float3 tint = mix(ice, violet, smoothstep(-0.72, 0.72, sin(phase * 2.0 + 0.6)));
    bool observatory = fmod(z, 120.0) >= 60.0;
    float3 accent = observatory ? float3(0.12, 1.0, 0.64) : float3(1.0, 0.41, 0.1);
    tint = mix(tint, mix(accent, observatory ? violet : ice, 0.5 + 0.5 * cos(phase * 6.0)), room);
    float3 white = float3(0.78, 0.94, 1.0);

    // Brushed panels, recessed channels and reflected light from the rails.
    float joint = abs(fract(z * 0.5 + 0.5) - 0.5) * 2.0;
    float rail = abs(u - 0.72);
    float lit = 0.55 + 0.45 * cos(phase * 4.0);
    float reflection = exp(-6.0 * rail);
    float3 color = float3(0.022, 0.034, 0.076) + tint * (0.035 + 0.11 * lit);
    color += tint * (0.22 * reflection + 0.08 * u * u);
    color *= 1.0 - 0.66 * strip(joint, 0.034, dz);
    color *= 1.0 - 0.77 * strip(u - 0.94, 0.06, du);
    color *= 1.0 - 0.58 * strip(rail, 0.092, du);
    color += tint * strip(rail - 0.1, 0.009, du) * 0.32;
    float light = (0.26 + 0.74 * lit) * (0.82 + 0.55 * p.treble);
    color += light * (tint * (0.44 * reflection + 0.7 * strip(rail, 0.04, du))
                      + white * strip(rail, 0.014, du));
    float marker = strip(joint - 0.34, 0.19, dz) * strip(u - 0.4, 0.027, du);
    color += float3(1.0, 0.39, 0.09) * marker * (0.8 + p.treble);

    if (room > 0.0) {
        // Stacked docking bays give the outer shell a different scale.
        float2 bay = float2((sector - face) * 12.0, section * 1.75);
        if (observatory) bay = float2(bay.x * 0.5, bay.y * 1.5);
        float2 cell = abs(fract(bay) - 0.5);
        float window = strip(cell.x, 0.31, du * 6.0) * strip(cell.y, 0.13, dz * 1.75);
        float occupied = smoothstep(0.35, 0.75, hashCell(floor(bay) + fmod(face + 12.0, 12.0) * 37.0));
        float3 ports = mix(accent, white, occupied) * window * occupied;
        color = mix(color, color * 0.34 + ports, room * (1.0 - smoothstep(0.54, 0.67, u)));
    }
    if (section >= 36.0 && section < 56.0) {
        float frame = smoothstep(0.91 - du, 0.91 + du, u);
        float3 glass = orbitalDock(universe(ray, px), ray, eye, p.travel, p.time, px, z - section);
        glass += tint * (0.025 + 0.1 * pow(u, 6.0));
        color = mix(glass, color + tint * strip(u - 0.94, 0.017, du), frame);
    }

    // A ray can meet the inner lip, the front face of an arch, or the wall behind it.
    float inner = depth - min(depth * 0.16, 0.073 * radius / incidence);
    float distanceToArch = 4.0 * fract((inner + p.travel) * 0.25);
    float front = 4.0 - distanceToArch;
    float width = depth - inner;
    float bevel = saturate(front / width);
    float arch = 1.0 - smoothstep(width - dz, width + dz, front);
    float lip = 1.0 - smoothstep(0.26 - dz, 0.26 + dz, distanceToArch);
    float glow = exp(-3.0 * min(front, distanceToArch));
    float3 metal = float3(0.025, 0.036, 0.085) + tint * (0.06 + 0.26 * bevel * bevel);
    metal += tint * 0.38 * strip(front - width * 0.79, 0.013, dz);
    metal *= 1.0 - 0.74 * strip(u - 0.97, 0.03, du);
    color = mix(color, metal, arch);
    color = mix(color, float3(0.025, 0.04, 0.09) + tint * 0.14, lip);
    float arcDistance = min(abs(distanceToArch - 0.09), front + 0.09);
    float arc = strip(arcDistance, 0.052, dz);
    float wave = 0.0;
    for (uint i = 0; i < 5; ++i) {
        float delta = abs(inner - p.ripples[i].radius);
        wave += p.ripples[i].intensity * (1.0 - smoothstep(0.0, 3.2, delta));
    }
    color += wave * (tint * (0.18 + 0.56 * glow) + white * (0.46 * arc + 0.24 * reflection));
    float gap = 1.0 - strip(u - 0.96, 0.04, du);
    color += (0.8 + 0.6 * p.pulse) * (tint * (0.39 * glow + arc * gap)
             + white * 0.76 * strip(arcDistance, 0.022, dz) * gap);

    float haze = 1.0 - exp(-0.031 * depth);
    float horizon = smoothstep(14.0, 58.0, depth);
    float3 fog = float3(0.09, 0.16, 0.46) + float3(0.36, 0.48, 0.54) * horizon;
    color = mix(color, fog, max(haze, max(horizon, 1.0 - detail)));
    color = color * (1.0 - gates.a) + gates.rgb;
    float slopeZ = dot(normal, tangent) + 8.0 * (hall(z + 0.5) - hall(z - 0.5));
    float3 wallNormal = normalize(float3(normal, -slopeZ));
    float polish = (1.0 - 0.8 * max(arch, lip)) * (1.0 - 0.65 * reflection)
                 * (1.0 - 0.52 * room) * (1.0 - smoothstep(10.0, 22.0, depth));
    // Reduce ghosting at panel joints and on transparent sections.
    polish *= 1.0 - 0.72 * strip(joint, 0.035, dz);
    if (section >= 36.0 && section < 56.0) polish *= 0.56;
    if (gateDepth < depth) polish = 0.0;
    color = traffic(color, motes, ray, min(depth, gateDepth), wallNormal, polish, px, p, flights);
    return saturate(color * (1.0 - 0.38 * smoothstep(0.78, 2.1, length(screen))));
}

kernel void tunnel(
    texture2d<float, access::write> luma [[texture(0)]],
    texture2d<float, access::write> chroma [[texture(1)]],
    constant VisualParameters& parameters [[buffer(0)]],
    uint2 block [[thread_position_in_grid]],
    uint index [[thread_index_in_threadgroup]],
    uint2 size [[threads_per_threadgroup]]
) {
    // Partial groups at the window edges may have fewer than 16 threads.
    threadgroup Flight flights[3];
    threadgroup float2 centers[16];
    for (uint i = index; i < 16; i += size.x * size.y) {
        if (i < 3) flights[i] = flight(i, parameters);
        centers[i] = centerline(4.0 * (floor(parameters.travel * 0.25) + 1.0 + i));
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float2 resolution = float2(luma.get_width(), luma.get_height());
    // Core Video surfaces in GPUI use full-range BT.601. Average chroma over each 2x2 block.
    float2 uv_sum = float2(0.0);
    for (uint y = 0; y < 2; ++y) {
        for (uint x = 0; x < 2; ++x) {
            uint2 pixel = block * 2 + uint2(x, y);
            float3 rgb = shade_tunnel(float2(pixel) + 0.5, resolution, parameters, flights, centers);
            float l = dot(rgb, float3(0.299, 0.587, 0.114));
            luma.write(float4(l, 0.0, 0.0, 1.0), pixel);
            uv_sum += float2((rgb.b - l) / 1.772, (rgb.r - l) / 1.402);
        }
    }
    chroma.write(float4(0.5 + 0.25 * uv_sum, 0.0, 1.0), block);
}
