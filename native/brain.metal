#include <metal_stdlib>
using namespace metal;

struct Neuron {
    packed_float3 position;
    uint style; // Band in the low two bits, surface flag in bit two.
};

struct Impulse {
    uint previous;
    uint start;
    uint end;
    uint band;
    float blend;
    float strength;
};

struct Frame {
    float2 viewport; // Logical pixels, as used by the original canvas.
    float2 yaw;
    float2 pitch;
    packed_float3 levels;
    float projection_scale;
};

struct Draw {
    uint edges;
    uint neurons;
    uint impulses;
};

enum Shape { Axon, Cell, Halo, Trail, Core };

struct Vertex {
    float4 position [[position]];
    float4 color;
};

constant float3 band_colors[] = {
    float3(255, 155, 99) / 255.0,
    float3(93, 226, 255) / 255.0,
    float3(184, 146, 255) / 255.0,
};

float3 project(const device Neuron& neuron, constant Frame& frame) {
    float3 p = neuron.position;
    float z = p.z * frame.yaw.y - p.x * frame.yaw.x;
    float depth = p.y * frame.pitch.x + z * frame.pitch.y;
    float perspective = frame.projection_scale * (1.0 + 0.042 * frame.levels[0])
        * (4.8 / (4.8 - depth));
    return float3(perspective * float2(p.x * frame.yaw.y + p.z * frame.yaw.x,
                                      z * frame.pitch.x - p.y * frame.pitch.y + 0.04),
                  depth);
}

uint depth_layer(float depth) {
    return uint(clamp((depth + 1.5) * (4.0 / 3.0), 0.0, 3.0));
}

float2 line_vertex(float2 start, float2 end, float width, uint vertex_index) {
    float2 delta = end - start;
    float span = length(delta);
    if (span < 0.01) return start;
    float2 offset = float2(-delta.y, delta.x) * (width * 0.5 / span);
    float2 corners[] = {start - offset, end - offset, end + offset, start + offset};
    constexpr uint indices[] = {0, 1, 2, 0, 2, 3};
    return corners[indices[vertex_index]];
}

float2 diamond_vertex(float2 center, float radius, uint vertex_index) {
    constexpr float2 offsets[] = {
        float2(0, -1), float2(1, 0), float2(0, 1), float2(-1, 0),
    };
    constexpr uint indices[] = {0, 1, 2, 0, 2, 3};
    return center + radius * offsets[indices[vertex_index]];
}

vertex Vertex brain_vertex(
    uint vertex_index [[vertex_id]], uint instance [[instance_id]],
    const device Neuron* neurons [[buffer(0)]],
    const device uint2* edges [[buffer(1)]],
    const device Impulse* impulses [[buffer(2)]],
    constant Frame& frame [[buffer(3)]],
    constant Draw& draw [[buffer(4)]]
) {
    // Run each primitive in the same back-to-front order as the CPU canvas.
    uint count = draw.impulses ? draw.impulses : draw.edges + draw.neurons;
    uint group = instance / count;
    uint index = instance % count;
    uint band = draw.impulses ? group / 3 : group % 3;
    uint layer = group / 3;
    uint shape = draw.impulses ? Halo + group % 3 : (index < draw.edges ? Axon : Cell);
    Vertex hidden = {float4(2, 2, 0, 1), float4(0)};
    float3 color = band_colors[band];
    float2 point;
    float alpha;
    float depth = float(layer);
    float energy = frame.levels[band];

    if (shape == Axon) {
        uint2 edge = edges[index];
        if ((neurons[edge.x].style & 3) != band) return hidden;
        float3 p = project(neurons[edge.x], frame);
        float3 q = project(neurons[edge.y], frame);
        if (depth_layer((p.z + q.z) * 0.5) != layer) return hidden;
        point = line_vertex(p.xy, q.xy, 0.32 + 0.14 * depth, vertex_index);
        alpha = 0.07 + 0.085 * depth + 0.18 * energy;
    } else if (shape == Cell) {
        const device Neuron& neuron = neurons[index - draw.edges];
        if ((neuron.style & 3) != band) return hidden;
        float3 p = project(neuron, frame);
        if (depth_layer(p.z) != layer) return hidden;
        float radius = (neuron.style & 4) ? 0.54 : 0.40;
        point = diamond_vertex(p.xy, radius + 0.17 * depth, vertex_index);
        alpha = 0.26 + 0.14 * depth + 0.22 * energy;
    } else {
        const device Impulse& impulse = impulses[index];
        if (impulse.band != band) return hidden;
        if ((shape == Halo && vertex_index >= 12) || (shape == Core && vertex_index >= 6)) {
            return hidden;
        }
        float2 p = project(neurons[impulse.start], frame).xy;
        float2 q = project(neurons[impulse.end], frame).xy;
        float2 head = mix(p, q, impulse.blend);
        if (shape == Halo) {
            point = vertex_index < 6 ? line_vertex(p, head, 3.6, vertex_index)
                : diamond_vertex(head, 4.0 + 2.0 * impulse.strength, vertex_index - 6);
            alpha = 0.15;
        } else if (shape == Trail) {
            float2 previous = project(neurons[impulse.previous], frame).xy;
            float2 tail = mix(previous, p, impulse.blend);
            if (vertex_index < 6) {
                point = line_vertex(tail, p, 0.75, vertex_index);
            } else if (vertex_index < 12) {
                point = line_vertex(p, head, 1.15, vertex_index - 6);
            } else {
                point = diamond_vertex(head, 1.9 + impulse.strength, vertex_index - 12);
            }
            alpha = 0.84;
        } else {
            point = diamond_vertex(head, 0.85 + 0.95 * impulse.strength, vertex_index);
            color = float3(242, 250, 255) / 255.0;
            alpha = 1.0;
        }
    }

    return {float4(point * float2(2, -2) / frame.viewport, 0, 1), float4(color * alpha, alpha)};
}

fragment float4 brain_fragment(Vertex input [[stage_in]]) {
    return input.color;
}
