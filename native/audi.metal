#include <metal_stdlib>
using namespace metal;

struct Wave { float radius, intensity; };
struct Drive {
    float travel, time, bass, treble, pulse, speed;
    Wave waves[5];
};

constexpr sampler photo(coord::normalized, address::clamp_to_edge, filter::linear);

// Reconstruct the two photographic layers once at load time. A cubic filter
// preserves edges during slow subpixel movement. Bound overshoot at highlights.
float4 cubicWeights(float t) {
    float t2 = t * t, t3 = t2 * t;
    return float4(-t + 2*t2 - t3, 2 - 5*t2 + 3*t3,
                  t + 4*t2 - 3*t3, t3 - t2) * 0.5;
}

kernel void preparePhoto(texture2d<float, access::read> src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         uint2 pixel [[thread_position_in_grid]]) {
    float2 pos = (float2(pixel) + 0.5) * 0.5 - 0.5;
    int2 start = int2(floor(pos)) - 1;
    int2 last = int2(src.get_width(), src.get_height()) - 1;
    float4 wx = cubicWeights(fract(pos.x)), wy = cubicWeights(fract(pos.y));
    float3 color = 0, average = 0, lo = 1, hi = 0;
    for (int j = 0; j < 4; ++j) {
        for (int i = 0; i < 4; ++i) {
            float3 c = src.read(uint2(clamp(start + int2(i,j), int2(0), last))).rgb;
            color += c * wx[i] * wy[j];
            average += c * (1.0 / 16.0);
            lo = min(lo, c);
            hi = max(hi, c);
        }
    }
    float3 detail = clamp(0.22 * (color - average), -0.035, 0.035);
    dst.write(float4(clamp(color + detail, lo, hi), 1.0), pixel);
}

float glow(float2 p) {
    return exp(-dot(p, p));
}

// Coordinates are in the original 1672 x 941 photograph. Project a rotating
// pattern into each rim ellipse, leaving the stationary brake and tire intact.
float rim(float2 q, float angle) {
    float r = length(q);
    if (r >= 1.0 || r <= 0.14) return 0.0;
    float spokes = cos(10.0 * (atan2(q.y, q.x) + angle));
    return smoothstep(0.14, 0.35, r) * (1.0 - smoothstep(0.84, 1.0, r)) * spokes;
}

// Silhouette of the Audi in source pixels, indexed by scanline (y, left, right).
constant float3 bodyEdges[] = {
    {213,1002,1054}, {215,948,1116}, {219,897,1171}, {225,856,1206},
    {232,822,1236}, {245,783,1260}, {266,750,1302}, {273,739,1310},
    {282,726,1314}, {325,660,1356}, {328,647,1359}, {338,630,1368},
    {347,621,1380}, {358,622,1397}, {361,606,1400}, {368,567,1407},
    {378,507,1410}, {390,451,1414}, {398,431,1416}, {416,403,1418},
    {440,371,1420}, {464,360,1425}, {491,338,1426}, {510,334,1425},
    {550,332,1417}, {595,332,1413}, {650,322,1398}, {678,333,1380}
};

float2 scanEdges(constant float3 *rows, uint b, float y) {
    uint a = 0;
    while (b > a + 1) {
        uint mid = (a + b) / 2;
        if (y < rows[mid].x) b = mid; else a = mid;
    }
    float3 lo = rows[a], hi = rows[b];
    return mix(lo.yz, hi.yz, (y - lo.x) / (hi.x - lo.x));
}

float bodyMask(float2 p) {
    if (p.y < 213.0) return 0.0;
    if (p.y >= 678.0) return 1.0;
    float2 edges = scanEdges(bodyEdges, sizeof(bodyEdges) / sizeof(bodyEdges[0]) - 1, p.y);
    return smoothstep(-1.3, 1.3, min(p.x - edges.x, edges.y - p.x));
}

float mirrorTile(float x) {
    return abs(2.0 * fract(x) - 1.0);
}

constant float2 frameSize = float2(1672, 941);

// Traced in the same pixel coordinates as the body. Leave the pillars,
// wipers, panel gaps and lamps outside the reflective surfaces.
constant float3 glassEdges[] = {
    {234, 929, 1028}, {238, 860, 1089}, {246, 798, 1085},
    {259, 777, 1078}, {288, 736, 1063}, {325, 687, 1044},
    {355, 648, 1029}, {360, 675, 1026}, {363, 973, 1017}
};
constant float3 hoodEdges[] = {
    {363, 621, 662}, {368, 576, 906}, {371, 557, 997},
    {382, 497, 946}, {394, 447, 885}, {413, 409, 826},
    {437, 383, 779}, {455, 371, 733}, {465, 389, 670},
    {470, 494, 589}
};

// Reuse the passing treetops for both outside scenery and reflected light.
float4 canopy(texture2d<float> image, float x, float y) {
    float cluster = 0.5 + 0.5 * sin(6.2831853 * x + 0.7 * sin(12.56637 * x));
    float2 tree = float2(178.0 + 153.0 * mirrorTile(x), 483.0 - 122.0 * saturate(y));
    float3 pine = image.sample(photo, tree / frameSize).rgb;
    float opacity = 1.0 - smoothstep(0.015, 0.145, pine.b - pine.r);
    float boundary = cluster + 0.14 * sin(37.699112 * x) + 0.16 * (pine.r - pine.b);
    float density = smoothstep(0.48 * y - 0.20, 0.48 * y + 0.22, boundary);
    return float4(pine, opacity * (1.0 - smoothstep(0.91, 1.0, y)) * density);
}

// Side glass, painted door skins and mirror in original photo coordinates.
constant float3 windowEdges[] = {
    {238,1159,1174}, {241,1138,1202}, {250,1124,1238},
    {263,1113,1265}, {279,1105,1290}, {301,1096,1315},
    {327,1087,1333}, {339,1092,1319}, {352,1096,1208}, {364,1098,1108}
};
constant float3 doorEdges[] = {
    {348,1313,1324}, {356,1234,1333}, {371,1093,1354},
    {396,1098,1363}, {425,1104,1352}, {452,1108,1339},
    {492,1112,1330}, {523,1114,1323}, {561,1116,1314},
    {592,1116,1235}, {635,1113,1119}
};
constant float3 mirrorEdges[] = {
    {318,1128,1136}, {327,1116,1183}, {343,1103,1206},
    {357,1105,1205}, {367,1100,1197}, {377,1090,1138},
    {392,1095,1126}, {409,1099,1111}
};

float sideMask(float2 p, bool glass) {
    if (glass ? (p.y < 238.0 || p.y >= 364.0) : (p.y < 348.0 || p.y >= 635.0)) return 0.0;
    float2 edges = glass ? scanEdges(windowEdges, 9, p.y) : scanEdges(doorEdges, 10, p.y);
    float edge = min(p.x - edges.x, edges.y - p.x);
    if (p.y >= 318.0 && p.y < 409.0) {
        float2 mirror = scanEdges(mirrorEdges, 7, p.y);
        edge = min(edge, max(mirror.x - p.x, p.x - mirror.y));
    }
    if (glass) {
        float h = p.y - 238.0;
        float pillar = 1185.0 + h * (0.54 - 0.0017 * h);
        float rear = 1264.0 + (p.y - 260.0) * (0.64 - 0.0016 * (p.y - 260.0));
        edge = min(edge, min(abs(p.x - pillar) - 10.0, abs(p.x - rear) - 4.0));
    } else {
        float handle = min(length((p - float2(1234,415)) / float2(20,17)),
                           length((p - float2(1347,394)) / float2(16,14)));
        float seam = 1256.0 - 27.0 * pow(saturate((407.0 - p.y) / 57.0), 2.0);
        edge = min(edge, min((handle - 1.0) * 14.0, abs(p.x - seam) - 1.0));
    }
    return smoothstep(0.0, glass ? 3.0 : 6.0, edge);
}

// The two painted left fenders wrap around the wheel openings. Follow the
// lamp, bumper intake and door seams without tinting the tire or wheel well.
constant float3 frontFender[] = {
    {366,1030,1066}, {378,1007,1087}, {388,957,1094}, {399,914,1097},
    {414,874,1101}, {429,847,1104}, {432,910,1105}, {440,916,1106},
    {458,902,1108}, {470,880,1109}, {481,839,1110}, {491,786,1111},
    {501,776,1112}, {505,846,1112}, {518,859,1113}, {555,865,1115},
    {629,869,1115}, {653,859,1113}, {681,844,1108}, {696,843,913}
};
constant float3 frontOpening[] = {
    {493,1022,1035}, {497,1011,1049}, {507,991,1063},
    {522,978,1075}, {544,963,1085}, {572,948,1093},
    {601,939,1097}, {638,927,1098}, {671,921,1095}, {696,916,1091}
};
constant float3 rearFender[] = {
    {349,1328,1370}, {367,1352,1399}, {386,1362,1408},
    {404,1361,1413}, {426,1352,1416}, {454,1339,1420},
    {496,1329,1424}, {535,1320,1418}, {558,1314,1414}, {583,1310,1323}
};
constant float3 rearOpening[] = {
    {449,1385,1397}, {455,1375,1407}, {470,1362,1414},
    {494,1352,1419}, {530,1342,1422}, {583,1334,1421}
};

float fenderMask(float2 p, bool rear) {
    if (rear ? (p.y < 349.0 || p.y >= 583.0) : (p.y < 366.0 || p.y >= 696.0)) return 0.0;
    float2 edges = rear ? scanEdges(rearFender, 9, p.y) : scanEdges(frontFender, 19, p.y);
    float edge = min(p.x - edges.x, edges.y - p.x);
    if (p.y >= (rear ? 449.0 : 493.0)) {
        float2 opening = rear ? scanEdges(rearOpening, 5, p.y) : scanEdges(frontOpening, 9, p.y);
        edge = min(edge, max(opening.x - p.x, p.x - opening.y));
    }
    float ends = rear ? min(p.y - 349.0, 583.0 - p.y) : min(p.y - 366.0, 696.0 - p.y);
    return smoothstep(0.0, 6.0, min(ends, edge));
}

float3 sideReflections(texture2d<float> image, texture2d<float> panorama,
                       float2 p, float3 base, float phase, float fender) {
    if (p.x < 776.0 || p.x > 1424.0 || p.y < 238.0 || p.y >= 696.0) return base;
    float glass = sideMask(p, true);
    bool rear = p.x > 1260.0;
    float paint = max(sideMask(p, false), fender);
    if (glass + paint <= 0.0) return base;

    // Project a single moving view across the whole flank, compressing it toward
    // the rear wheel. Vertical curvature folds the horizon along the beltline.
    float u = (p.x - 1100.0) / 260.0;
    float v = (p.y - 368.0 + 24.0 * u) / (290.0 - 94.0 * u);
    float sweep = 0.82 + 0.89 * u + 0.39 * u * u - 0.19 * v;
    float crease = exp(-pow(abs(v - 0.18) * 12.0, 2.0));
    float height = glass > 0.0 ? 0.24 - 1.54 * v
                               : 0.89 - 1.31 * v - 0.28 * crease;
    if (fender > 0.0) {
        // Bend the reflection along the raised arch, keeping the same travel
        // clock and tangent as the doors where the panels meet.
        float bend = rear ? smoothstep(1330.0, 1400.0, p.x)
                          : 1.0 - smoothstep(930.0, 1100.0, p.x);
        float2 q = rear ? (p - float2(1380,568)) / float2(61,138)
                        : (p - float2(1015,678)) / float2(112,208);
        float lip = exp(-pow(abs(length(q) - 1.0) * 8.0, 2.0));
        sweep -= 0.46 * min(u, 0.0) * min(u, 0.0);
        sweep += 0.085 * bend * q.x * lip;
        height += bend * (0.13 * lip - 0.10 * q.x);
    }
    float x = sweep - 60.0 * phase;
    float4 pine = canopy(image, x, height);
    float2 skyUV = float2(mirrorTile(0.32 + 0.26 * sweep - phase),
                          0.36 - 0.32 * height);
    float3 sky = panorama.sample(photo, skyUV).rgb;
    if (glass > 0.0) {
        float3 view = mix(sky, pine.rgb * 0.66, pine.a);
        return mix(base, 0.35 * base + view * float3(0.40, 0.44, 0.46), glass);
    }

    // Softer reflections below the shoulder, with a narrow guardrail highlight.
    float4 soft = 0.5 * pine + 0.25 * (canopy(image, x - 0.024, height + 0.04)
                                    + canopy(image, x + 0.024, height - 0.04));
    float2 blur = float2(0.004, 0.009);
    float3 haze = 0.25 * (panorama.sample(photo, skyUV + blur).rgb
                        + panorama.sample(photo, skyUV - blur).rgb
                        + panorama.sample(photo, skyUV + float2(blur.x, -blur.y)).rgb
                        + panorama.sample(photo, skyUV - float2(blur.x, -blur.y)).rgb);
    float3 reflected = mix(mix(haze, float3(0.55, 0.57, 0.59), 0.44), soft.rgb, soft.a);
    float band = v - 0.39 + 0.08 * sin(u * 3.14);
    float rail = exp(-band * band * 720.0);
    float post = smoothstep(0.76, 0.99, cos(6.2831853 * (2.3 * sweep - 178.0 * phase)));
    float strength = 1.0 - smoothstep(0.29, 0.62, v);
    // Reduce the baked pine silhouette between the lamp and wheel arch.
    // Preserve the body line and let the moving tree layer supply the detail.
    float3 coat = base;
    if (fender > 0.0 && !rear) {
        float fade = smoothstep(463.0, 498.0, p.y) * (1.0 - smoothstep(502.0, 562.0, p.y));
        float patch = fade * (1.0 - smoothstep(20.0, 60.0, abs(p.x - 902.0)));
        float3 graphite = mix(float3(0.33, 0.39, 0.46), float3(0.13, 0.15, 0.17),
                              smoothstep(470.0, 560.0, p.y));
        coat = mix(base, graphite, 0.83 * patch);
    }
    float3 finish = coat * (1.0 - 0.26 * soft.a) + 0.26 * (reflected - 0.23);
    finish += float3(0.13, 0.11, 0.08) * rail * (1.0 - post);
    float lower = smoothstep(0.38, 0.58, v) * (1.0 - smoothstep(0.79, 0.98, v));
    float sweepLight = 0.5 - soft.a;
    float3 roadTint = coat * (1.0 + 0.29 * lower * sweepLight);
    return mix(base, mix(roadTint, finish, strength), paint);
}

float3 reflections(texture2d<float> image, texture2d<float> panorama, float2 p,
                   float3 base, float phase) {
    if (p.x >= 776.0 && p.x <= 1424.0) {
        float fender = fenderMask(p, p.x > 1260.0);
        if (p.x >= 1087.0 || fender > 0.0)
            return sideReflections(image, panorama, p, base, phase, fender);
    }
    if (p.y < 234.0 || p.y >= 470.0 || p.x < 371.0) return base;
    bool glass = p.y < 363.0;
    float2 edges = glass ? scanEdges(glassEdges, 8, p.y) : scanEdges(hoodEdges, 9, p.y);
    float v = glass ? (p.y - 234.0) / 129.0 : (p.y - 363.0) / 107.0;
    float border = min(p.x - edges.x, edges.y - p.x);
    float mask = smoothstep(0.0, 11.0, border) * smoothstep(0.0, 0.085, min(v, 1.0 - v));
    if (mask <= 0.0) return base;

    // Approximate the rake of the glass and the curved clear coat separately.
    // The crease on the hood bends the reflected horizon along the panel.
    float u = glass ? (p.x - 787.0 + 143.0 * v) / (304.0 + 83.0 * v)
                    : (p.x - 572.0 + 256.0 * v) / 423.0;
    float curve = (u - 0.5) * (u - 0.5);
    float ridge = exp(-90.0 * (u - 0.69) * (u - 0.69));
    float elevation = glass ? 0.96 - 0.58 * v - 0.91 * curve
                            : 0.28 + 0.64 * v + 0.16 * ridge - 0.64 * curve;
    float azimuth = glass ? 0.24 + 0.56 * u + 0.10 * v
                          : 0.02 + 0.63 * u + 0.22 * v - 0.045 * ridge;
    float2 skyUV = float2(mirrorTile(0.32 + 0.26 * azimuth - phase),
                          0.31 - 0.29 * elevation);
    // Low-pass the compressed skyline so rock detail does not shimmer in motion.
    float2 dx = glass ? float2(0.001, 0.002) : float2(0.002, 0.005);
    float2 dy = float2(-dx.x, 1.7 * dx.y);
    float3 sky = 0.28 * panorama.sample(photo, skyUV).rgb
               + 0.18 * (panorama.sample(photo, skyUV + dx).rgb
                       + panorama.sample(photo, skyUV - dx).rgb
                       + panorama.sample(photo, skyUV + dy).rgb
                       + panorama.sample(photo, skyUV - dy).rgb);
    sky = mix(sky, float3(0.48, 0.58, 0.67), glass ? 0.22 : 0.46);
    float x = azimuth - 60.0 * phase;
    float blur = glass ? 0.003 : 0.012;
    float4 tree = 0.5 * canopy(image, x, elevation)
                + 0.25 * canopy(image, x - blur, elevation + blur)
                + 0.25 * canopy(image, x + blur, elevation - blur);
    float3 environment = mix(sky, tree.rgb * 0.68, tree.a);
    if (glass) {
        // Keep the driver visible through the lower right of the windshield.
        float weight = 1.0 - 0.83 * smoothstep(0.53, 0.89, u) * smoothstep(0.2, 0.8, v);
        float3 tinted = environment * float3(0.34, 0.39, 0.42);
        return mix(base, base * 0.51 + tinted, mask * weight);
    }
    float3 sheen = (environment - 0.34) * (0.23 + 0.08 * ridge);
    return base * (1.0 - 0.17 * mask * tree.a) + mask * sheen;
}

float3 railSample(texture2d<float> image, float x, float height) {
    float y = 512.0 - 0.058 * x + height * (1.0 - 0.00034 * x);
    return image.sample(photo, float2(x, min(y, 686.0 - 0.131 * x)) / frameSize).rgb;
}

// Camera projection in source pixels, shared by road and roadside posts.
constant float2 roadHorizon = float2(2100, 430);
constant float roadTravel = 23.0;
constant float roadDepth = 470.0;
constant float shoulderHeight = 265.0;

float3 landscape(texture2d<float> image, texture2d<float> panorama, float2 p, float phase) {
    // Crossfade the two ends of the panorama over the same stretch of lake.
    float u = fract(0.13 + p.x / 1830.0 - phase);
    float2 sky = float2(0.953 * u, p.y / 552.0);
    float3 distant = panorama.sample(photo, sky).rgb;
    if (u < 0.049) {
        distant = mix(panorama.sample(photo, sky + float2(0.953, 0)).rgb,
                      distant, smoothstep(0.0, 0.049, u));
    }
    // Extract two ranks of pines against the blue water in the original shot.
    // Vary their projected height and spacing with distance from the camera.
    float scale = 1.0 - 0.00037 * p.x;
    float railY = 512.0 - 0.058 * p.x;
    float baseline = railY + 4.0;
    for (int i = 0; i < 2; ++i) {
        float x = p.x / scale / (480.0 + 430.0 * i) - phase * (25.0 + 35.0 * i);
        float height = (155.0 + 167.0 * i) * scale;
        float y = (baseline - p.y) / height;
        if (y > 1.0) continue;
        float4 pine = canopy(image, x, y);
        distant = mix(distant, pine.rgb, pine.a);
    }
    // The rail and road markings converge beyond the right side of the frame.
    if (p.y > railY - 4.0) {
        // At the shoulder z = 265 * roadScale. Project the posts with
        // the same travel rate as the asphalt immediately below them.
        float roadScale = 1.0 - p.x / roadHorizon.x;
        float x = fract(48.0 * (roadDepth / shoulderHeight * (1.0 / roadScale - 1.0) / roadTravel - phase));
        // Put the overlap on the empty span, away from the upright post.
        float srcX = 12.0 + 255.0 * fract(x + 0.75);
        float3 rail = railSample(image, srcX, (p.y - railY) / scale);
        if (srcX < 62.0) {
            float3 end = railSample(image, srcX + 255.0, (p.y - railY) / scale);
            rail = mix(end, rail, smoothstep(12.0, 62.0, srcX));
        }
        distant = mix(distant, rail, smoothstep(-4.0, 2.0, p.y - railY));
    }
    return distant;
}

// The side sill reveals a wedge of pavement between the tires. Below the
// bumper, trace the underside instead of treating the entire row as bodywork.
constant float3 underbody[] = {
    {678,331,1380}, {683,329,1091}, {699,329,1087}, {710,341,1084},
    {720,365,1080}, {728,400,1077}, {742,412,1072}, {755,431,1067},
    {764,456,1061}, {769,878,1058}, {790,891,1044}, {804,916,1031},
    {813,947,1016}, {819,980,996}
};

float carCoverage(float2 p) {
    float car;
    if (p.y < 678.0) {
        car = bodyMask(p);
    } else if (p.y < 819.0) {
        float2 bounds = scanEdges(underbody, sizeof(underbody) / sizeof(underbody[0]) - 1, p.y);
        car = smoothstep(-1.0, 2.0, min(p.x - bounds.x, bounds.y - p.x));
    } else {
        return 0.0;
    }
    if (p.x > 1090.0 && p.x < 1320.0 && p.y > 625.0) {
        float sill = max(688.0 - 0.34 * (p.x - 1100.0), 632.0);
        float tire = min(p.x - 1091.0, 1287.0 + 0.43 * (p.y - 632.0) - p.x);
        car *= 1.0 - smoothstep(0.0, 3.0, min(tire, p.y - sill));
    }
    return car;
}

// Periodic value noise stretched in the direction of travel. Shorter
// strokes fade in the distance to keep the road from sparkling.
float aggregate(float lane, float depth, float frequency, float repeats) {
    float2 uv = float2(lane * frequency, fract(depth) * repeats);
    float2 cell = floor(uv);
    float2 f = smoothstep(0.0, 1.0, fract(uv));
    float next = cell.y + 1.0 < repeats ? cell.y + 1.0 : 0.0;
    float4 seed = cell.x * 131.0 + float4(0,131,0,131) + 313.0 * float4(cell.yy, next, next);
    float4 h = fract(seed * 0.1031);
    h *= h + 33.33;
    h = fract(h * (h + h));
    return mix(mix(h.x,h.y,f.x), mix(h.z,h.w,f.x), f.y) - 0.5;
}

// A single inverse projection for every visible piece of pavement. Both
// coordinates are constant on a moving road point, including across a loop.
float3 pavement(float2 p, float3 original, float phase,
                constant Drive& d) {
    float z = p.y - roadHorizon.y;
    float lane = (roadHorizon.x - p.x) / z;
    float depth = roadDepth / z - roadTravel * phase;
    float scale = 1.0 - p.x / roadHorizon.x;
    float footprint = z / lane;
    float grain = 0.18 * aggregate(lane, depth, 16.0, 5.0)
                + 0.19 * aggregate(lane, depth, 40.0, 11.0) * smoothstep(22.0, 125.0, footprint)
                + 0.13 * aggregate(lane, depth, 88.0, 22.0) * smoothstep(95.0, 290.0, footprint);
    float shade = sin(6.2831853 * depth + 0.34 * lane);
    float shade2 = sin(18.849556 * depth - 0.29 * lane);
    float light = 1.0 + 0.13 * shade + 0.08 * shade2;
    float3 asphalt = mix(float3(0.36, 0.32, 0.29), float3(0.63, 0.54, 0.46),
                         smoothstep(0.0, 0.62, z / 510.0));
    asphalt *= 1.0 - 0.22 * smoothstep(4.8, 7.9, lane);
    float white = 1.0 - smoothstep(max(0.0, 5.0 * scale - 1.4), 5.0 * scale + 1.4, abs(z - 352.0 * scale));
    float yellowDist = min(abs(z - 1245.0 * scale), abs(z - 1330.0 * scale));
    float yellow = 1.0 - smoothstep(19.0 * scale, 34.0 * scale, yellowDist);
    asphalt = mix(asphalt, float3(0.86, 0.83, 0.77), 0.82 * white);
    asphalt = mix(asphalt, float3(0.97, 0.69, 0.39), 0.94 * yellow);

    // Preserve the fixed cast shadow and ambient occlusion at the wheels,
    // while letting the same moving aggregate pass through the shade.
    float nearEdge = min(1015.0 - 0.196 * p.x, 1210.0 - 0.39 * p.x);
    float farEdge = max(798.0 - 0.18 * p.x, 679.0);
    float shadow = smoothstep(-3.0, 3.0, min(p.y - farEdge, nearEdge - p.y));
    float3 dark = min(original, float3(0.095, 0.11, 0.13));
    float3 surface = mix(asphalt * light, dark * (1.0 + 0.05 * shade), shadow);
    float stripe = sin(59.0 * lane + 3.0 * sin(17.0 * lane));
    float glint = pow(saturate(stripe), 8.0) *
                  pow(saturate(cos(25.132741 * depth - 4.0 * lane)), 4.0);
    surface *= 1.0 + grain;
    surface += float3(1.0, 0.74, 0.46) * glint * saturate(d.speed / 5.0) * (0.02 + 0.05 * d.bass);
    return surface;
}

float3 trackingShot(texture2d<float> image, texture2d<float> panorama, float2 p,
                    float3 original, constant Drive& d, thread float& road) {
    float phase = d.travel / (200.0 * 6.2831853);
    float scale = 1.0 - p.x / roadHorizon.x;
    float edge = roadHorizon.y + shoulderHeight * scale;
    float ground = smoothstep(-8.0, 7.0, (p.y - edge) / scale);
    float car = carCoverage(p);
    road = ground * (1.0 - car);
    if (car < 1.0) {
        float3 background = original;
        if (ground < 1.0) background = landscape(image, panorama, p, phase);
        if (ground > 0.0) background = mix(background, pavement(p, original, phase, d), ground);
        original = mix(background, original, car);
    }
    return reflections(image, panorama, p, original, phase);
}

float3 drive(texture2d<float> image, texture2d<float> panorama, float2 uv, constant Drive& d) {
    float3 color = image.sample(photo, uv).rgb;
    float2 p = uv * float2(1672, 941);
    float road;
    color = trackingShot(image, panorama, p, color, d, road);
    float rolling = saturate(d.speed / 5.0);
    float2 front = p - float2(1017, 672);
    front.x += front.y * 0.075;
    float2 rear = p - float2(1372, 567);
    rear.x += rear.y * 0.10;
    float spokes = rim(front / float2(73, 110), d.travel)
                 + rim(rear / float2(35, 77), d.travel);
    color *= 1.0 + 0.24 * rolling * spokes;

    float3 ice = float3(0.51, 0.81, 1.0);
    float light = saturate(1.9 * d.treble + 0.74 * d.pulse);
    float2 led = p - float2(798, 469);
    led.y += 0.126 * led.x + 0.00052 * led.x * led.x;
    float2 farLed = p - float2(377, 450);
    farLed.y += 1.24 * farLed.x;
    float halo = glow(led / float2(92, 15)) + glow(farLed / float2(18, 10));
    float2 lamp = p - float2(829, 532);
    float flare = glow(lamp / 21.0) + 0.38 * glow(lamp / float2(122, 3));
    color += ice * (light * halo + d.pulse * flare);
    color += ice * (0.27 * light * glow((p - float2(291, 820)) / float2(299, 44)));

    if (road > 0.0) {
        float shine = 0.0;
        for (uint i = 0; i < 5; ++i) {
            float2 offset = (p - float2(1017, 794)) / float2(690, 139);
            offset.x += 0.65 * offset.y;
            float delta = abs(length(offset) - d.waves[i].radius);
            shine += d.waves[i].intensity * (exp(-delta * 54.0) + 0.36 * exp(-delta * 8.0));
        }
        color += ice * road * shine * 0.77;
    }
    return saturate(color);
}

kernel void audi(
    texture2d<float, access::write> luma [[texture(0)]],
    texture2d<float, access::write> chroma [[texture(1)]],
    texture2d<float, access::sample> image [[texture(2)]],
    texture2d<float> panorama [[texture(3)]],
    constant Drive& d [[buffer(0)]],
    uint2 block [[thread_position_in_grid]]
) {
    float2 resolution = float2(luma.get_width(), luma.get_height());
    float image_aspect = float(image.get_width()) / float(image.get_height());
    float relative_aspect = resolution.x / (resolution.y * image_aspect);
    float2 crop = min(float2(relative_aspect, 1.0 / relative_aspect), 1.0);
    float zoom = 1.016 + 0.025 * d.bass + 0.018 * d.pulse;
    crop /= zoom;
    float2 center = float2(0.5 + 0.007 * sin(0.2 * d.travel), 0.5 + 0.005 * sin(0.3 * d.travel));
    float2 uv_sum = float2(0.0);
    for (uint y = 0; y < 2; ++y) {
        for (uint x = 0; x < 2; ++x) {
            uint2 pixel = block * 2 + uint2(x, y);
            float2 uv = ((float2(pixel) + 0.5) / resolution - 0.5) * crop + center;
            float3 rgb = drive(image, panorama, uv, d);
            float l = dot(rgb, float3(0.299, 0.587, 0.114));
            luma.write(float4(l, 0.0, 0.0, 1.0), pixel);
            uv_sum += float2((rgb.b - l) / 1.772, (rgb.r - l) / 1.402);
        }
    }
    chroma.write(float4(0.5 + 0.25 * uv_sum, 0.0, 1.0), block);
}
