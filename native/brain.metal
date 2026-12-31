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
    float phase;
    float discharge;
    float reveal;
};

struct Vertex {
    float4 position [[position]];
    float3 normal;
    float3 view;
    float occlusion;
    float3 activity;
    float reveal [[flat]];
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
            normalize(rotate_brain(tissue[index].normal, frame)), view, tissue[index].occlusion, activity, frame.reveal};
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
    // Screen blending accumulates transmitted light. Thin the face-on tissue
    // more than the glancing edges, keeping the outline of each fold.
    transmission *= 1.0 - input.reveal * (0.84 - 0.48*edge);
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
        return {project_brain(view, frame), offset, tint * weight * (0.29-0.18*frame.reveal)};
    }
    index -= samples.x;
    float3 view = rotate_brain(clouds[index].center, frame);
    float2 offset = corners[corner] * 1.75;
    float power = clouds[index].intensity * smoothstep(-1.45, 0.8, view.z);
    view.xy += offset * clouds[index].radius;
    return {project_brain(view, frame), offset, band_color(clouds[index].band) * power * (1.35-1.05*frame.reveal)};
}

fragment float4 halo_fragment(Halo input [[stage_in]]) {
    float d2 = dot(input.offset, input.offset);
    float glow = (0.27 * exp2(-3.5 * d2) + 0.12 * exp2(-1.8 * d2));
    return float4(input.emission * glow, 1.0);
}

// A peripheral field of dendrites. Distance along each ribbon also drives
// the moving highlight, so a pulse reaches both sides of a fork together.
struct Field {
    float4 position [[position]];
    float2 uv;
    float3 tint;
    float power;
    float energy;
    float kind [[flat]];
};

float seed01(float x) {
    return fract(sin(x * 78.233 + 3.2) * 4375.41);
}

float2 direction(float angle) {
    return float2(cos(angle), sin(angle));
}

float2 fiber(float t, float key, float phase) {
    float bend = 0.16 * sin(t*6.0 + key) + 0.06*sin(t*14.0 + phase + key)
               + 0.018*sin(t*32.0 + key) + 0.14*sin(phase + key);
    return float2(t, t*bend);
}

float2 orient(float2 p, float angle) {
    float2 axis = direction(angle);
    return axis*p.x + float2(-axis.y,axis.x)*p.y;
}

vertex Field field_vertex(uint vertexID [[vertex_id]], uint i [[instance_id]],
                          constant uint& hubs [[buffer(0)]], constant Frame& f [[buffer(2)]]) {
    constexpr float2 corners[] = {float2(-1,-1),float2(1,-1),float2(-1,1),float2(1,1)};
    float2 scale = float2(f.viewport.y/f.viewport.x,1.0);
    uint ribbons = hubs*21;
    float time = f.phase;
    if (i >= ribbons+hubs) {
        float k = float(i-ribbons-hubs);
        float depth = seed01(k+26.0);
        float2 p = float2(seed01(k*3.0),seed01(k*3.0+1.0))-0.5;
        p += scale*((0.012+0.042*depth)*direction(time+k)+0.026*depth*float2(f.yaw.x,f.pitch.x));
        float2 uv = corners[vertexID];
        float size = 0.0024+0.011*powr(depth,8.0);
        float power = (0.19+0.12*sin(3.0*time+k)+0.17*f.levels[2])
                    * smoothstep(0.28,0.68,length(p/scale));
        float3 tint = mix(float3(0.18,0.67,1),float3(0.92,0.48,1),seed01(k+50.0));
        return {float4(2.0*(p+uv*size*scale),0,1),uv,tint,power,depth,2};
    }
    bool core = i >= ribbons;
    uint hub = core ? i-ribbons : i/21;
    float key = float(hub);
    float side = (hub%2 == 0) ? -1.0 : 1.0;
    float depth = (hub < 4) ? 1.0 : (hub < 8 ? 0.62 : 0.32);
    float2 center = float2(side*(0.29+0.19*seed01(key+9.0)),
                          (float(hub/2%3)-1.0)*0.35+0.21*(seed01(key)-0.5));
    center += scale*depth*(0.022*direction(time+key*2.7)+0.042*float2(f.yaw.x,f.pitch.x));
    uint band = (hub/2 + hub%2)%3;
    float energy = saturate(f.levels[band]);
    float3 base = mix(float3(0.09,0.55,1),float3(0.56,0.23,1),seed01(key+18.0));
    float3 tint = mix(base,band_color(band),0.58*energy);
    float power = depth*(0.48+0.45*energy);
    if (core) {
        float2 uv = corners[vertexID];
        float2 p = center + uv*scale*(0.18+0.18*depth);
        return {float4(2.0*p,0,1),uv,tint,power*smoothstep(0.29,0.55,length(center/scale)),1.0-depth,1};
    }
    uint fork = i%3;
    float branch = float(i/3);
    float angle = 0.8976*(branch+0.65*seed01(branch))+key;
    float span = (0.19+0.28*seed01(branch+4.7))*(0.52+0.48*depth);
    float start = fork == 0 ? 0.0 : (fork == 1 ? 8.0/24.0 : 14.0/24.0);
    float t = float(vertexID/2)/24.0;
    float u = t*(1.0-start);
    float2 origin = orient(fiber(start,branch,time),angle);
    if (fork != 0) angle += (fork == 1 ? -0.65 : 0.77);
    float2 point = center+scale*span*(origin+orient(fiber(u,branch+float(fork),time),angle));
    float width = (fork == 0 ? 0.0047 : 0.0035)*(0.55+0.45*depth);
    float v = vertexID%2 == 0 ? -1.0 : 1.0;
    float2 tangent = normalize(orient(fiber(u+0.01,branch+float(fork),time)
                                      - fiber(u-0.01,branch+float(fork),time),angle));
    float2 p = point+v*width*float2(-tangent.y,tangent.x)*scale;
    float phase = 1.4*fract(time*0.15915494*(3.0+float(band))+key*0.37)-0.2;
    float mask = smoothstep(0.28,0.59,length(point/scale));
    float fade = (1.0-t*t)*(fork == 0 ? 1.0 : 0.64);
    return {float4(2.0*p,0,1),float2(v,start+u-phase),tint,power*mask*fade,energy,0};
}

fragment float4 field_fragment(Field in [[stage_in]]) {
    float r2 = dot(in.uv,in.uv);
    if (in.kind == 2) return float4(in.tint*in.power*exp2(-5.0*r2),1);
    if (in.kind == 1) {
        float r = sqrt(r2);
        float glow = 0.23*exp2(-6.0*r2)+0.85*exp2(-48.0*r)+1.8*exp2(-2200.0*r2);
        return float4(in.tint*in.power*glow,1);
    }
    float pulse = in.energy*exp2(-530.0*in.uv.y*in.uv.y);
    float x2 = in.uv.x*in.uv.x;
    // Widen narrow lines over the pixel footprint while conserving energy.
    float footprint = fwidth(in.uv.x);
    float filter = 1.0+3.0*footprint*footprint;
    float line = 0.24*exp2(-5.0*x2)+0.68*rsqrt(filter)*exp2(-26.0*x2/filter);
    return float4(in.tint*in.power*line*(0.82+4.0*pulse),1);
}

struct Connection {
    packed_float3 start;
    packed_float3 end;
    uint band;
    uint kind;
    uint parent;
};

struct Network {
    float4 position [[position]];
    float2 uv;
    float3 tint;
    float power;
    float flash;
    float energy;
    uint kind [[flat]];
};

// The endpoints and bend stay in model space. Only the ribbon width faces
// the viewer, so the path rotates with the tissue even during a drag.
vertex Network network_vertex(uint vertexID [[vertex_id]], uint index [[instance_id]],
                              const device Connection* links [[buffer(0)]],
                              constant Frame& f [[buffer(2)]]) {
    Connection link = links[index];
    float3 a = link.start, b = link.end;
    float key = float(index);
    float energy = saturate(f.levels[link.band]);
    float3 tint = mix(float3(0.20,0.58,1.0),band_color(link.band),0.85*energy);
    float age = 1.0-f.discharge;
    float burst = smoothstep(0.0,0.09,age)*smoothstep(0.0,0.42,f.discharge);
    if (link.kind == 2) {
        constexpr float2 corners[] = {float2(-1,-1),float2(1,-1),float2(-1,1),float2(1,1)};
        float2 uv = corners[vertexID];
        float3 view = rotate_brain(a,f);
        float front = 0.12+0.88*smoothstep(-0.65,0.65,view.z);
        float wave = length(a)-1.42*age;
        float flash = burst*exp2(-36.0*wave*wave);
        view.xy += uv*(0.063+0.042*flash);
        return {project_brain(view,f),uv,tint,front*(0.65+energy),front*flash,energy,2};
    }
    bool bridge = link.kind == 1;
    bool branch = link.kind == 3;
    bool forward = branch || (index&1) != 0;
    float cycles = (bridge || branch) ? 23.0 : 34.0;
    float clock = f.phase*cycles/6.2831853 + seed01(branch ? float(link.parent) : key);
    // The bridge reaches its receiving node at 5/6 of the cycle. Wrap the
    // child's clock in the quiet gap so its tail can finish across phase zero.
    float head = 1.5*fract(clock)-0.25;
    if (branch) head = (fract(clock - 5.0/6.0 + 0.2)-0.2)*7.5;
    if (vertexID >= 66) {
        constexpr float2 corners[] = {float2(-1,-1),float2(1,-1),float2(-1,1),float2(1,1)};
        float2 uv = corners[vertexID-66];
        float elapsed = (head-1.0) * (branch ? 1.0/7.5 : 1.0/1.5);
        // Local pulses repeat faster, so finish their flash before the next cycle.
        float life = elapsed*(24.0/cycles)/(link.kind == 0 ? 0.11 : 0.155);
        float3 view = rotate_brain(forward ? b : a,f);
        float depth = 0.15+0.85*smoothstep(-0.78,0.72,view.z);
        float intensity = energy*depth*(bridge ? 2.2 : (branch ? 1.65 : 0.75));
        if (life < 0.0 || life >= 1.0 || intensity < 0.018)
            return {float4(2,2,0,1),uv,tint,0,0,0,4};
        view.xy += uv*(bridge ? 0.19 : 0.125);
        return {project_brain(view,f),orient(uv,key),tint,intensity,life,energy,4};
    }
    if (branch && (head <= -0.12 || head >= 1.42 || energy <= 0.001))
        return {float4(2,2,0,1),float2(0),tint,0,0,0,3};
    float t = float(vertexID/2)/32.0;
    float3 bend = float3(sin(key),cos(2.0*key),sin(3.0*key))*0.035;
    if (bridge) {
        bend = float3(0,0.09+0.12*sin(key*2.7),-0.29*(a.z+b.z));
    }
    // A small side-to-side deviation breaks up parallel arcs without moving the anchors.
    float ripple = bridge ? 0.014 : 0.005;
    float3 twist = float3(0, sin(16.0*t+key),cos(21.0*t+key))*ripple;
    float3 slope = float3(0, 16.0*cos(16.0*t+key),-21.0*sin(21.0*t+key))*ripple;
    if (branch) {
        // Fixed irregularities in model space keep the spark attached during rotation.
        float3 axis = normalize(b-a);
        float3 jitter = float3(sin(key+47.0*t),sin(31.0*t-key),cos(54.0*t+key));
        float3 velocity = float3(47.0*cos(key+47.0*t),31.0*cos(31.0*t-key),-54.0*sin(54.0*t+key));
        twist += 0.015*(jitter-axis*dot(axis,jitter));
        slope += 0.015*(velocity-axis*dot(axis,velocity));
    }
    float3 p = mix(a,b,t)+4.0*t*(1.0-t)*(bend+twist);
    float3 view = rotate_brain(p,f);
    float3 tangent = rotate_brain(b-a+4.0*((1.0-2.0*t)*(bend+twist)+t*(1.0-t)*slope),f);
    float2 axis = tangent.xy + view.xy*tangent.z/(7.5-view.z);
    float2 normal = float2(-axis.y,axis.x)*rsqrt(max(1e-8,dot(axis,axis)));
    float depth = 0.11+0.89*smoothstep(-0.78,0.72,view.z);
    float distanceFromCenter = bridge ? abs(t-0.5)*2.0*length(t<0.5 ? a : b) : length(p);
    float wave = distanceFromCenter-1.42*age;
    float flash = burst*exp2(-40.0*wave*wave);
    float v = vertexID%2 == 0 ? -1.0 : 1.0;
    view.xy += normal*v*(bridge ? 0.046 : (branch ? 0.031 : 0.023));
    float distance = (forward ? t : 1.0-t)-head;
    float power = (bridge ? 1.0 : 0.47)*depth;
    if (branch) {
        float gate = smoothstep(-0.12,0.06,head)*(1.0-smoothstep(1.0,1.42,head));
        power = depth*gate*sqrt(energy)*2.4;
        flash = 0.0;
    }
    return {project_brain(view,f),float2(v,distance),tint,power,power*flash,energy,link.kind};
}

fragment float4 network_fragment(Network in [[stage_in]]) {
    float3 gold = float3(1.0,0.52,0.10);
    if (in.kind == 4) {
        float life = in.flash;
        float r = length(in.uv);
        float2 rays = abs(in.uv);
        float ray = min(rays.x,rays.y);
        float ring = r-(0.06+0.74*life);
        float flare = 1.7*exp2(-52.0*r*r)+0.66*exp2(-7.0*r*r)
                    + exp2(-600.0*ray*ray-2.9*r*r)+0.60*exp2(-420.0*ring*ring);
        float envelope = smoothstep(0.0,0.09,life)*(1.0-smoothstep(0.10,1.0,life));
        return float4((in.tint+0.31)*in.power*flare*envelope,1);
    }
    if (in.kind == 2) {
        float r = dot(in.uv,in.uv);
        float3 emission = in.tint*in.power+gold*in.flash*1.6;
        return float4(emission*(0.35*exp2(-7.0*r)+1.55*exp2(-118.0*r)),1);
    }
    float x2 = in.uv.x*in.uv.x;
    float d = in.uv.y;
    float head = exp2(-430.0*d*d);
    float trail = exp2(-65.0*d*d)*smoothstep(-0.03,0.03,-d);
    float pixel = fwidth(in.uv.x);
    float filter = 1.0+36.0*pixel*pixel;
    float core = rsqrt(filter)*exp2(-160.0*x2/filter);
    float halo = exp2(-6.0*x2);
    float3 color = in.tint*in.power*(0.32+in.energy)*(0.58*core+0.095*halo);
    if (in.kind == 3) color *= 1.0-smoothstep(-0.02,0.06,d);
    color += in.power*in.energy*(in.tint+0.28)*(head+0.35*trail)*(2.4*core+0.55*halo);
    color += in.flash*(gold+0.18)*(2.8*core+0.78*halo);
    return float4(color,1);
}
