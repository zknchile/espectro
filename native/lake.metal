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

constant float3 sun_direction = float3(-0.19483805, 0.11398026, 0.97419025);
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
        float branch = fract(position * (7.0 + 3.0 * variation) + variation);
        float needles = horizon_noise(113.0 * position + index * 2.0);
        float tiers = (0.54 + 0.46 * branch) * (0.81 + 0.35 * needles);
        float crown = (0.83 + 0.35 * variation) * saturate(1.0 - position) * tiers;
        float sides = 1.0 - smoothstep(crown - blur * spacing, crown + blur * spacing,
                                       abs(column - center));
        float top = 1.0 - smoothstep(tree_height - blur, tree_height + blur, view.y);
        coverage = max(coverage, sides * top);
    }
    return max(coverage, 1.0 - smoothstep(0.0, 0.013, view.y));
}

float hash2(float2 p) {
    float3 h = fract(p.xyx * float3(0.1031, 0.11369, 0.13787));
    h += dot(h, h.yzx + 19.19);
    return fract((h.x + h.y) * h.z);
}

float noise2(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash2(i), hash2(i + float2(1,0)), f.x),
               mix(hash2(i + float2(0,1)), hash2(i + 1.0), f.x), f.y);
}

float terrain(float2 q) {
    float h = 0.0, weight = 0.5;
    for (int i = 0; i < 6; ++i) {
        h += weight * noise2(q);
        q = float2(1.68*q.x + 1.19*q.y, -1.19*q.x + 1.68*q.y) + 13.5;
        weight *= 0.51;
    }
    return h;
}

float peak(float x, float center, float height, float slope) {
    return height - abs(x - center) * slope;
}

// Project the ridge down the face of each peak. Varying the sample position
// with altitude makes gullies converge toward their summit.
float alpine(float x) {
    float left = max(peak(x,-0.75,0.305,0.78), peak(x,-0.525,0.237,0.86));
    float right = max(peak(x,0.476,0.355,0.82), peak(x,0.72,0.256,0.94));
    float ridge = max(max(left, right), peak(x,0.145,0.219,0.63));
    ridge = max(ridge, peak(x,1.02,0.315,0.8));
    return max(ridge, 0.035) + 0.078 * (horizon_noise(x * 14.0 + 20.0) - 0.5)
        + 0.044 * (horizon_noise(x * 42.0) - 0.5)
        + 0.023 * (horizon_noise(x * 94.0) - 0.5)
        + 0.009 * (horizon_noise(x * 260.0) - 0.5);
}

float3 mountains(float2 v, float height, float glow) {
    float down = max(height - v.y, 0.0);
    float side = v.x > -0.20 ? 1.0 : -1.0;
    float2 p = float2(v.x, v.y);
    float rock = terrain(p * float2(24.0, 13.0));
    float ridge = v.x + 0.47 * side * v.y + (rock - 0.5) * 0.083;
    float folds = terrain(float2(ridge * 36.0, v.y * 7.0));
    float grain = terrain(p * 141.0);
    float gullies = terrain(float2(ridge * 123.0, v.y * 38.0));
    float exposure = side * (alpine(v.x + 0.018) - alpine(v.x - 0.018)) * 14.0;
    float face = smoothstep(0.28, 0.68, folds + exposure * 0.29 + 0.37 * (gullies-0.5) + 0.24 * (grain-0.5));
    float snow = smoothstep(0.218, 0.241, v.y + (rock-0.48) * 0.19
                            + (grain-0.5) * 0.11 + 0.039 * face + 0.105 * (gullies-0.5) - 0.13 * down);
    float3 shadow = mix(float3(0.106,0.126,0.235), float3(0.49,0.50,0.67), snow);
    float3 lit = mix(float3(0.57,0.30,0.32), float3(1.0,0.77,0.64), snow);
    float3 color = mix(shadow, lit, face) * (0.74 + 0.36 * grain + 0.16 * gullies);
    float mist = 0.14 + 0.79 * exp(-9.0 * max(v.y-0.04,0.0));
    return mix(color, mix(float3(0.51,0.41,0.55), float3(1.0,0.57,0.38), glow), mist);
}

// Shore coordinates use the same angular projection as the reflected view.
constant float cabinX = 0.575;
constant float3 amber = float3(1.0, 0.44, 0.105);

float box(float2 p, float2 halfSize, float aa) {
    float2 d = abs(p) - halfSize;
    return 1.0 - smoothstep(-aa, aa, max(d.x, d.y));
}

float3 cabin(float3 background, float2 v, float aa) {
    float2 p = v - float2(cabinX, 0.008);
    if (abs(p.x) > 0.21 || p.y > 0.16) return background;
    float3 dark = float3(0.031,0.026,0.046);
    float3 color = background + amber * 0.18 * exp(-24.0 * length(p - float2(0.0,0.025)));
    float bank = 0.013 + 0.005 * horizon_noise(95.0 * v.x) - 0.16 * abs(p.x-0.02);
    color = mix(color, dark, 1.0 - smoothstep(bank-aa,bank+aa,p.y));
    // Gable, timber siding, chimney and the roof plane facing the sunset.
    float x = p.x + 0.023;
    float roof = 0.094 - 1.08 * abs(x);
    float siding = 0.80 + 0.20 * sin(1280.0*p.y);
    float3 wood = float3(0.23,0.092,0.052) * siding;
    float facade = box(float2(x,p.y-0.045),float2(0.046,0.045),aa)
                 * (1.0 - smoothstep(roof-aa,roof+aa,p.y));
    color = mix(color,wood,facade);
    color = mix(color,wood * 0.54,box(p-float2(0.050,0.023),float2(0.027,0.023),aa));
    float chimney = box(p-float2(0.031,0.090),float2(0.006,0.020),aa);
    chimney = max(chimney,box(p-float2(0.031,0.11),float2(0.008,0.002),aa));
    color = mix(color,dark,chimney);
    float2 tiles = float2(x - (0.096 - p.y) / 1.08 - 0.029, p.y-0.07);
    color = mix(color,float3(0.072,0.059,0.09) + 0.017*cos(tiles.x*580.0),
                box(tiles,float2(0.032,0.029),aa));
    float eave = box(float2(x,p.y-roof),float2(0.052,0.005),aa);
    color = mix(color,dark,eave);
    color += amber * 0.53 * box(float2(x,p.y-roof+0.005),float2(0.049,0.001),aa);
    // Warm panes with dark timber mullions.
    float2 front = float2(x,p.y-0.034);
    float panes = box(front,float2(0.032,0.024),aa)
                * smoothstep(1.04,1.04+aa*44.0,(roof-p.y)*56.0);
    float beams = box(float2(abs(x)-0.014,p.y-0.034),float2(0.0019,0.026),aa);
    beams = max(beams, box(front-float2(0,0.006),float2(0.04,0.0019),aa));
    float dormer = box(float2(x,p.y-0.066),float2(0.011,0.005),aa);
    float side = box(float2(abs(p.x-0.05)-0.012,p.y-0.024),float2(0.006,0.012),aa);
    float windows = max(max(panes * (1.0-beams),dormer),side);
    color = mix(color,float3(1.0,0.83,0.39) - float3(0,0.24,0.21)*smoothstep(0.01,0.065,p.y),windows);
    color += amber * (0.34 * exp(-39.0*length(front)) + 0.23 * exp(-56.0*length(p-float2(0.05,0.02))));
    float deck = box(p-float2(-0.037,0.002),float2(0.126,0.003),aa);
    float piles = box(p-float2(-0.08,0),float2(0.08,0.009),aa)
                * (1.0 - smoothstep(0.05,0.08,abs(fract(p.x*27.0)-0.5)));
    color = mix(color,dark,max(deck,piles));
    float2 lantern = p - float2(-0.13,0.018);
    color = mix(color,dark,box(lantern+float2(0,0.009),float2(0.0015,0.009),aa));
    color += amber * (0.6*exp(-93.0*length(lantern)) + box(lantern,float2(0.002,0.003),aa));
    return color;
}

constant float2 panoramaSize = float2(3.2, 0.8);

kernel void lake_panorama(texture2d<float, access::write> image [[texture(0)]],
                          uint2 pixel [[thread_position_in_grid]]) {
    float2 size = float2(image.get_width(),image.get_height());
    float2 v = ((float2(pixel)+0.5)/size - float2(0.5,0.0)) * panoramaSize;
    float aa = panoramaSize.y / size.y;
    float2 sun = sun_direction.xy / sun_direction.z;
    float distance = length(v-sun);
    float glow = exp(-3.5 * distance);
    float3 sky = mix(float3(1.0,0.53,0.31),float3(0.67,0.34,0.48),smoothstep(0.06,0.26,v.y));
    sky = mix(sky,float3(0.065,0.13,0.31),smoothstep(0.16,0.49,v.y));
    sky += float3(0.35,0.30,0.23) * glow;


    float valley = smoothstep(0.045,0.78,abs(v.x-sun.x));
    float distant = 0.044 + 0.13*valley + 0.11*horizon_noise(v.x*5.0+2.0)*valley
                   + 0.04*horizon_noise(v.x*22.0+1.0) + 0.012*horizon_noise(v.x*92.0);
    sky = mix(sky, mix(float3(0.44,0.31,0.48),float3(1.0,0.61,0.39),glow),
              1.0-smoothstep(distant-aa,distant+aa,v.y));
    float ridge = alpine(v.x);
    float visibleSky = smoothstep(max(ridge,distant)-aa,max(ridge,distant)+aa,v.y);
    if (v.y < ridge + aa)
        sky = mix(sky,mountains(v,ridge,glow),1.0-smoothstep(ridge-aa,ridge+aa,v.y));

    if (v.y < 0.27) {
        float hills = 0.018 + valley * (0.07 + 0.085*horizon_noise(v.x*4.8+19.2))
                    + 0.021*horizon_noise(v.x*17.0+2.0);
        float far = tree_line(float2(v.x,v.y-hills), 205.0, 0.013, 67.0, aa);
        float3 haze = mix(float3(0.26,0.26,0.40),float3(0.92,0.49,0.35),glow);
        sky = mix(sky, mix(float3(0.11,0.14,0.25),haze,0.44+0.45*exp(-22.0*v.y)),far);
        float land = 0.004 + valley * (0.014 + 0.061*horizon_noise(v.x*4.0+22.0));
        float trees = tree_line(float2(v.x,v.y-land),96.0,0.027+0.039*valley,23.0,aa);
        float mist = exp(-48.0*v.y) * (0.46+0.30*horizon_noise(v.x*12.0));
        float3 forest = mix(float3(0.033,0.075,0.135),haze,mist + 0.42*glow);
        sky = mix(sky,forest,trees);
        float bank = smoothstep(0.34,0.81,abs(v.x+0.04));
        float near = tree_line(v,45.0,bank*(0.10+0.12*horizon_noise(v.x*6.0))+0.001,34.0,aa);
        sky = mix(sky,float3(0.014,0.037,0.075)+0.054*exp(-27.0*v.y),near*bank);
        visibleSky *= (1.0-far) * (1.0-trees) * (1.0-near*bank);
        sky = cabin(sky,v,aa);
    }
    // Above the peaks the sky is always visible. Reuse that part of
    // the alpha channel for a filtered, wind-driven cloud density map.
    if (v.y >= 0.44) {
        float2 uv = float2(v.x * 3.0, (v.y - 0.44) * 42.0 + v.x * 0.8);
        visibleSky = terrain(uv + 0.72 * noise2(uv * 0.74));
    }
    image.write(float4(saturate(sky),visibleSky),pixel);
}

constant float tau = 6.28318530718;

// Frequencies repeat over the same 20*tau seconds as the lake clock.
float flock(float2 v, float t, float group, float aa) {
    float cycle = fract(t * (3.0 + group) / (20.0*tau) + 0.416 + group*0.91);
    float x = (cycle-0.5) * 3.8 * (1.0-2.0*group);
    float y = 0.272 - 0.096 * group + 0.029 * sin(0.35*t+group*4.0);
    float2 p = v - float2(x,y);
    p.x *= 1.0-2.0*group;
    if (p.x > 0.04 || p.x < -0.38 || abs(p.y) > 0.13) return 0.0;
    float alpha = 0.0;
    float scale = 1.0 - 0.34 * group;
    for (int i = 0; i < 9; ++i) {
        float n = float(i);
        float rank = floor((n+1.0)*0.5);
        float jitter = hash_cell(n + 43.0*group);
        float side = (i % 2 == 0) ? 1.0 : -1.0;
        float2 offset = float2(-rank * 0.072 + jitter * 0.026,
            rank * side * 0.019 + 0.01*sin(0.95*t+n) + 0.008*jitter) * scale;
        float2 q = p - offset;
        float span = (0.012 + 0.009*jitter) * scale;
        if (abs(q.x) > span + aa || abs(q.y) > span + aa) continue;
        float u = saturate(abs(q.x)/span);
        float flap = sin((10.0 + n*0.25)*t + n*3.6);
        float lift = 0.27 + 0.49*flap * smoothstep(-0.8,0.4,sin(1.25*t+n));
        float arc = span * (u*lift + 0.22*sin(3.14159*u)) + q.x * 0.15*sin(t+n);
        float width = span * (0.093 - 0.075*u);
        float wing = (1.0-smoothstep(width-aa,width+aa,abs(q.y-arc)))
                   * (1.0-smoothstep(span-aa,span+aa,abs(q.x)));
        float body = 1.0-smoothstep(0.11*span-aa,0.11*span+aa,length(q*float2(0.72,1.4)));
        alpha = max(alpha,max(wing,body));
    }
    // Attenuate subpixel silhouettes in the filtered water reflection.
    float coverage = min(1.0, 0.0024*scale / aa);
    return alpha * (0.95-0.25*group) * coverage * smoothstep(0.0,0.06,min(cycle,1.0-cycle));
}

// A full evening and return occupy half the lake clock. All animation
// derives from that clock, so a paused lake can reuse its last frame.
struct Evening {
    float dark;
    float2 sun;
    float2 moon;
};

Evening evening(float t) {
    float phase = 0.5 - 0.5 * cos(0.10*t);
    return Evening{smoothstep(0.04,0.78,phase),
                   float2(-0.20,0.117-0.195*phase),
                   float2(-0.09+0.18*phase,0.025+0.30*phase)};
}

float stars(float2 v, float t, float aa, float density) {
    float2 grid = density*v;
    float2 cell = floor(grid);
    float seed = hash2(cell);
    float2 delta = fract(grid) - 0.16 - 0.68*float2(hash2(cell+34.2), hash2(cell-23.7));
    float size = 0.00048 + 0.00146*pow(seed,12.0);
    float width = max(aa*0.76, size);
    float r2 = dot(delta,delta) / (density*density*width*width);
    float twinkle = 0.82 + 0.18*sin(1.85*t + 57.0*seed);
    return (exp(-r2) + 0.095*exp(-0.09*r2)) * twinkle * size/width * smoothstep(0.35,0.97,seed);
}

float3 nightSky(float2 v, float t, Evening e, float aa) {
    float3 sky = mix(float3(0.19,0.265,0.48),float3(0.012,0.023,0.098),smoothstep(0.02,0.46,v.y));
    float2 q = v - e.moon;
    float r = length(q);
    float halo = exp(-9.0*r);
    sky += float3(0.23,0.36,0.53)*halo;
    sky += float3(0.83,0.91,1.0) * (1.0-halo) *
        (stars(v,t,aa,16.0) + 0.6*stars(v,t,aa,31.0));
    if (r < 0.10) {
        float rock = terrain(q*97.0 + 4.2);
        float3 disc = float3(0.84,0.925,1.0) * (0.78 + 0.37*rock);
        sky += float3(0.24,0.28,0.32)*exp(-58.0*abs(r-0.033));
        sky = mix(sky,disc,1.0-smoothstep(0.033-aa,0.033+aa,r));
    }
    return sky;
}

// Wind at emission time determines the bend of each rising parcel.
float breeze(float t) {
    return 0.57*sin(1.35*t) + 0.29*sin(2.05*t+0.3) + 0.14*cos(3.1*t);
}

float3 smoke(float3 color, float2 v, float t, float dark) {
    float2 q = v - float2(cabinX+0.031,0.119);
    if (q.y <= 0.0 || q.y > 0.19 || abs(q.x) > 0.27) return color;
    float age = q.y / 0.19;
    float wind = breeze(t-4.0*age);
    float x = q.x - q.y*(0.14+0.87*age+0.23*wind);
    float width = 0.004 + 0.036*age;
    float phase = 55.0*q.y - 2.4*t;
    float density = exp(-x*x/(width*width)) * (0.74 + 0.16*sin(phase) + 0.10*sin(2.0*phase+110.0*x));
    density *= smoothstep(0.0,0.025,age) * (1.0-smoothstep(0.08,0.98,age));
    return mix(color,mix(float3(1.0,0.78,0.68),float3(0.48,0.57,0.73),dark),0.55*density);
}

float3 landscape(float3 ray, float lod, float t, Evening e, texture2d<float, access::sample> panorama) {
    constexpr sampler s(coord::normalized, s_address::mirrored_repeat, t_address::clamp_to_edge, filter::linear, mip_filter::linear);
    float2 v = ray.xy / max(ray.z,0.20);
    float4 scene = panorama.sample(s, float2(0.5,0.0) + v / panoramaSize, level(lod));
    float3 color = scene.rgb;
    float visibleSky = v.y > 0.409 ? 1.0 : scene.a;
    float aa = exp2(lod) * panoramaSize.y / panorama.get_height();
    float dist = length(v-e.sun);
    float solar = 1.0-smoothstep(0.026-aa,0.026+aa,dist);
    color += visibleSky * float3(0.55,0.39,0.15)*exp(-15.0*dist);
    color = mix(color,float3(1.0,0.99,0.84),solar*visibleSky);
    // Retain the cabin's own emission while cold skylight replaces the sunset.
    float value = dot(scene.rgb,float3(0.27,0.61,0.12));
    float3 night = float3(0.22,0.39,0.72)*value + float3(0.004,0.009,0.032);
    if (abs(v.x-cabinX) < 0.19 && v.y < 0.115) {
        float lit = smoothstep(0.035,0.26,scene.r-scene.b);
        night = mix(night,scene.rgb,lit);
        night += amber * 0.16 * exp(-30.0*length(v-float2(cabinX-0.018,0.034)));
    }
    if (visibleSky > 0.001 && e.dark > 0.0)
        night = mix(night,nightSky(v,t,e,aa),visibleSky);
    color = mix(color,night,e.dark);
    if (visibleSky > 0.001 && v.y > 0.08 && v.y < 0.67) {
        // Blend two samples half a cycle apart to hide the wind reset.
        float phase = fract(t / (20.0*tau));
        float2 uv = float2(0.5 + v.x / panoramaSize.x, (0.44 + 0.5 * v.y) / panoramaSize.y);
        float a = panorama.sample(s,uv - float2(0.5*phase,0), level(lod)).a;
        float b = panorama.sample(s,uv - float2(0.5*fract(phase+0.5),0), level(lod)).a;
        float vapor = mix(a,b,0.5+0.5*cos(t*0.05));
        float clouds = smoothstep(0.45,0.70,vapor)*smoothstep(0.08,0.23,v.y);
        float glow = exp(-3.5*length(v-sun_direction.xy/sun_direction.z));
        float3 silver = mix(float3(1.0,0.58,0.42),float3(0.37,0.27,0.45),smoothstep(0.54,0.76,vapor));
        silver = mix(silver + glow*0.2, float3(0.068,0.10,0.22) + 0.26*exp(-8.0*length(v-e.moon)),e.dark);
        color = mix(color, silver, clouds * 0.78 * visibleSky * (1.0-smoothstep(0.49,0.67,v.y)));
    }

    float birds = 0.0;
    if (v.y > 0.075 && v.y < 0.42)
        birds = max(flock(v,t,0.0,aa),flock(v,t,1.0,aa));
    return smoke(mix(color,float3(0.055,0.047,0.092),birds*(1.0-e.dark)),v,t,e.dark);
}

// The first component is height; the other two are its horizontal derivatives.
float3 swell(float2 point, float2 direction, float frequency, float phase, float amplitude) {
    float angle = frequency * dot(point, direction) + phase;
    return amplitude * float3(sin(angle), frequency * cos(angle) * direction);
}

float3 water_surface(float2 point, constant VisualParameters& p) {
    float height = 0.004 + 0.012 * p.bass;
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
            float strength = 0.032 * wave.intensity * smoothstep(0.0, 0.65, distance);
            float crest = cos(phase);
            float slope = -7.4 * sin(phase) * envelope - 4.0 * width / 1.40 * crest;
            surface += strength * envelope * float3(crest * envelope, slope * outward);
        }
    }
    return surface;
}

// A short mooring line sags between a fixed cleat and the moving bow.
float3 skiff(float3 color, float2 v, float t, float dark, float aa) {
    if (v.x < 0.195 || v.x > 0.465 || abs(v.y) > 0.135) return color;
    float pitch = 0.034*sin(1.65*t) + 0.017*cos(2.45*t);
    float2 center = float2(0.312+0.006*sin(0.65*t),-0.031+0.003*sin(1.95*t));
    float2 p = v-center;
    float3 hull = float3(0.038,0.021,0.035);
    float2 cleat = float2(cabinX-0.146,0.014);
    float2 bow = center + float2(0.077,0.033+0.077*pitch);
    float u = saturate((v.x-bow.x)/(cleat.x-bow.x));
    float rope = mix(bow.y,cleat.y,u) - 0.018*u*(1.0-u);
    if (v.x > bow.x && v.x < cleat.x)
        color = mix(color,hull,1.0-smoothstep(0.0,aa*1.45,abs(v.y-rope)));
    float reflection = step(p.y,0.0);
    float chop = sin(410.0*p.y+1.65*t)+0.5*sin(742.0*p.y-2.35*t);
    p.x += reflection*chop*0.006;
    float x = p.x/0.082;
    float h = abs(p.y) - pitch*p.x;
    float lip = 0.021 + 0.014*x*x;
    float bottom = 0.039*smoothstep(0.57,1.06,abs(x));
    float edge = aa*(1.0 + 1.5*reflection);
    float mask = smoothstep(bottom-edge,bottom+edge,h)*(1.0-smoothstep(lip-edge,lip+edge,h))
               * (1.0-smoothstep(0.98,1.02,abs(x)));
    float3 planks = mix(float3(0.29,0.105,0.038),hull,0.52+0.4*dark);
    float trim = 1.0 - smoothstep(0.0005,0.0018+edge,abs(h-lip+0.003));
    planks += float3(0.91,0.57,0.26)*trim*0.72;
    float3 boat = mix(color,planks,mask);
    float oar = box(float2(p.x+0.014,h-0.024+0.17*p.x),float2(0.048,0.0015),edge);
    boat = mix(boat,hull,oar);
    float2 lamp = float2(p.x-0.048,h-0.031);
    boat = mix(boat,hull,box(lamp,float2(0.005,0.009),edge));
    boat += amber * (1.2*box(lamp,float2(0.0025,0.005),edge) + 0.75*exp(-116.0*length(lamp)));
    float strength = 0.47 * (1.0-smoothstep(0.01,0.061,h));
    return mix(boat,color,reflection*(1.0-strength));
}

float3 shade_lake(float2 screen, float2 resolution, Evening e, constant VisualParameters& p,
                  texture2d<float, access::sample> panorama) {
    float3 ray = normalize(float3(screen, 1.0));
    float lod = max(0.0, log2(2.0 * panorama.get_height() / (1.62 * panoramaSize.y * resolution.y)));
    if (ray.y >= 0.0) return clamp(landscape(ray, lod, p.time, e, panorama), 0.0, 1.0);

    // Intersect the view ray with the displaced water and reflect it about the local normal.
    float3 camera = float3(0.0, 1.75, -5.2);
    float depth = -camera.y / min(-0.001, ray.y);
    float2 point = camera.xz + depth * ray.xz;
    // Refine the water intersection near moving rings. Fade subpixel
    // swells before they alias into a band of noise at the far shore.
    if (depth < 40.0) {
        for (int i = 0; i < 2; ++i) {
            float h = water_surface(point, p).x;
            depth = (h - camera.y) / ray.y;
            point = camera.xz + depth * ray.xz;
        }
    }
    float3 water = water_surface(point, p);
    float detail = (0.002 + 0.005 * p.treble) * (1.0 - smoothstep(10.0, 28.0, depth));
    float2 grain = float2(
        sin(dot(point, float2(18.8, 9.6)) - 4.35 * p.time),
        cos(dot(point, float2(-11.0, 21.6)) - 5.15 * p.time)
    );
    float footprint = 2.0 * depth * depth / (camera.y * resolution.y * 1.62);
    float rippleFilter = 1.0 - smoothstep(0.15, 0.65, footprint);
    float grainFilter = 1.0 - smoothstep(0.03, 0.16, footprint);
    float2 slope = (water.yz * rippleFilter + grain * detail * grainFilter)
                 * (1.0 - smoothstep(9.0, 35.0, depth));
    float3 normal = normalize(float3(-slope.x, 1.0, -slope.y));
    float3 reflected = reflect(ray, normal);
    reflected.y = abs(reflected.y);
    float roughness = 1.2 + 2.4 * smoothstep(0.015, 0.19, length(slope)) + 1.2 * (1.0 - grainFilter);
    float3 reflection = landscape(reflected, lod + roughness, p.time, e, panorama);
    float grazing = 1.0 - saturate(dot(-ray, normal));
    float fresnel = 0.18 + 0.82 * pow(grazing, 3.1);
    float3 deep = mix(float3(0.012,0.068,0.12),float3(0.024,0.21,0.25),
                      smoothstep(0.04,0.22,length(slope)));
    deep *= mix(float3(1.0),float3(0.26,0.38,0.61),e.dark);
    float3 lake = mix(deep, reflection, fresnel * 0.94);
    float alignment = saturate(dot(normalize(float3(e.sun,1)), reflected));
    float gloss = 0.31 * pow(alignment, 95.0) + 0.82 * pow(alignment, 980.0);
    lake += sunlight * gloss * (1.0-smoothstep(0.1,0.55,e.dark)) * (0.34 + 0.38 * p.treble + 0.22 * p.pulse);
    // Small capillary ripples stretch the amber window light down the
    // water even where the distant main swells are filtered out.
    float along = -screen.y;
    if (e.dark > 0.0) {
        float lunar = saturate(dot(normalize(float3(e.moon,1)),reflected));
        float streak = noise2(float2(screen.x*63.0+sin(p.time),along*365.0+2.0*cos(p.time)));
        float dx = (screen.x-e.moon.x+0.81*slope.x+0.045*(streak-0.5))/(0.018+0.17*along);
        float trail = exp(-dx*dx)*exp(-4.6*abs(along-e.moon.y))*smoothstep(0.32,0.79,streak);
        lake += float3(0.52,0.76,1.0)*e.dark*(0.47*trail+0.27*pow(lunar,148.0)+0.55*pow(lunar,1450.0));
    }
    if (abs(screen.x - cabinX) < 0.23 && along < 0.46) {
        float phase = 0.95*p.time;
        float streak = noise2(float2(screen.x*54.0+sin(phase),along*510.0+2.0*cos(phase)));
        float spread = 0.026 + 0.15*along;
        float dx = (screen.x - cabinX + 0.013 + slope.x*0.72 + 0.033*(streak-0.5))/spread;
        float fade = exp(-10.0*along) * smoothstep(0.0,0.018,along);
        lake += amber * fade * exp(-dx*dx) * (0.22 + 1.6*smoothstep(0.46,0.86,streak));
    }
    return saturate(lake);
}

// Two depths of sunlit pollen. The drift stays inside each cell so that
// particles keep their identity through the loop and across a pause.
float3 pollen(float2 v, float t, float px) {
    float2 offset = v - sun_direction.xy / sun_direction.z;
    float shaft = exp(-2.1*abs(offset.x) - 3.5*abs(v.y+0.09));
    float sum = 0.0;
    for (int layer = 0; layer < 2; ++layer) {
        float density = layer == 0 ? 8.0 : 4.0;
        float2 grid = v * density + float(layer)*31.6;
        float2 cell = floor(grid);
        float seed = hash2(cell);
        float phase = seed*tau;
        float2 drift = float2(0.21*sin(t*0.55+phase),0.24*cos(t*0.4+phase*3.0));
        float2 q = fract(grid) - 0.5 - drift - 0.36*(float2(hash2(cell+6.4),hash2(cell-3.1))-0.5);
        float dist = length(q)/density;
        float radius = mix(0.00065,0.0027,seed*seed) * (layer == 0 ? 0.76 : 1.4);
        float width = max(px*0.65,radius);
        float d = dist/width;
        float glint = 0.23 + 0.77 * smoothstep(-0.5,0.95,sin(t*1.15+phase*5.0));
        sum += (exp(-d*d) + 0.14*exp(-0.078*d*d)) * glint * radius/width;
    }
    return float3(1.0,0.75,0.34) * sum * (0.23+2.1*shaft);
}

// Rooted sedges and reed heads frame the lower corners. Wind bends the
// tips more than the bases and travels across the bank with a phase lag.
float3 reeds(float3 color, float2 pos, float aspect, float t, float dark, float px) {
    float edge = 0.5*aspect - abs(pos.x);
    if (pos.y > 0.34 || edge > 0.51) return color;
    float side = sign(pos.x);
    float width = min(0.40, aspect*0.25);
    float3 shade = mix(float3(0.021,0.053,0.065),float3(0.009,0.018,0.048),dark);
    for (int layer=0; layer<2; ++layer) {
        float spacing = layer == 0 ? 0.019 : 0.035;
        float row = floor(edge/spacing);
        for (int j=-5; j<=5; ++j) {
            float index = row+float(j);
            float seed = hash_cell(81.0+index+side*24.0+float(layer)*57.0);
            float root = (index+seed)*spacing;
            float height = (0.095+0.185*seed) * (1.0-smoothstep(0.0,width,root));
            if (height < 0.006 || pos.y > height+0.028) continue;
            float u = saturate(pos.y/height);
            float lean = 0.30*(hash_cell(index+5.2)-0.24) - side*0.14*breeze(t+side*root*2.0);
            float bend = height*lean*u*u;
            float d = edge-root-bend;
            float blade = (layer == 0 ? 0.003 : 0.005) * (1.0 - u*u);
            float aa = px*(layer == 0 ? 0.9 : 1.5);
            float leaf = (1.0-smoothstep(blade-aa,blade+aa,abs(d))) * (1.0-smoothstep(height-aa,height+aa,pos.y));
            float head = 0.0;
            if (seed > 0.73 && layer == 0) {
                float y = pos.y-height;
                float stalk = d - 2.0*lean*max(y,0.0);
                float2 tuft = float2(stalk,max(abs(y-0.007)-0.010,0.0));
                head = 1.0-smoothstep(0.0038-aa,0.0038+aa,length(tuft));
                leaf = max(leaf,box(float2(d,pos.y-0.5*height),float2(0.0015,0.5*height),aa));
            }
            float3 rim = mix(amber,float3(0.34,0.57,0.86),dark);
            float3 grass = shade*(0.52+seed) + rim * ((0.16+0.20*dark)*seed*u) * smoothstep(-0.0005,0.0025,d);
            color = mix(color,grass,max(leaf,head));
        }
    }
    return color;
}

kernel void lake(
    texture2d<float, access::write> luma [[texture(0)]],
    texture2d<float, access::write> chroma [[texture(1)]],
    texture2d<float, access::sample> panorama [[texture(2)]],
    constant VisualParameters& parameters [[buffer(0)]],
    uint2 block [[thread_position_in_grid]]
) {
    float2 resolution = float2(luma.get_width(), luma.get_height());
    Evening e = evening(parameters.time);
    float2 uv_sum = float2(0.0);
    for (uint y = 0; y < 2; ++y) {
        for (uint x = 0; x < 2; ++x) {
            uint2 pixel = block * 2 + uint2(x, y);
            float2 view = ((resolution - 2.0*(float2(pixel)+0.5))/resolution.y - float2(0,0.30))
                        * float2(-1,1) / 1.62;
            float3 rgb = shade_lake(view, resolution, e, parameters, panorama);
            float px = 1.0/resolution.y;
            rgb = skiff(rgb,view,parameters.time,e.dark,px*1.23);
            float2 pos = (float2(pixel)+0.5)/resolution.y;
            pos = float2(pos.x-0.5*resolution.x*px,1.0-pos.y);
            rgb = reeds(rgb,pos,resolution.x*px,parameters.time,e.dark,px);
            rgb = saturate(rgb + (1.0-0.87*e.dark)*pollen(view, parameters.time, 2.0/(1.62*resolution.y)));
            float l = dot(rgb, float3(0.299, 0.587, 0.114));
            luma.write(float4(l, 0.0, 0.0, 1.0), pixel);
            uv_sum += float2((rgb.b - l) / 1.772, (rgb.r - l) / 1.402);
        }
    }
    chroma.write(float4(0.5 + 0.25 * uv_sum, 0.0, 1.0), block);
}
