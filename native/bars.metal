#pragma clang fp contract(off)

constant uint bar_count = 32;
constant uint segment_count = 24;

struct BarsParameters {
    float2 origin;
    float2 size;
    float2 device_size;
    float device_scale;
    float padding;
    float levels[bar_count];
    float peaks[bar_count];
};

float snap_edge(float device_coordinate) {
    // GPUI rounds half-ties toward zero when painting quads.
    return copysign(ceil(abs(device_coordinate) - 0.5), device_coordinate);
}

bool contains_pixel(float start, float end, float pixel, float scale) {
    return pixel >= snap_edge(start * scale) && pixel < snap_edge(end * scale);
}

float3 color_rgb(uint hex) {
    return float3((uint3(hex) >> uint3(16, 8, 0)) & 255) / 255.0;
}

uint bars_color(float2 pixel, constant BarsParameters& bars) {
    const uint background = 0x101c15;
    const uint peak_color = 0xe3f98a;
    float2 point = (pixel + 0.5) / bars.device_scale;
    float pitch = bars.size.x / float(bar_count);
    int index = clamp(int(floor((point.x - bars.origin.x) / pitch)), 0, int(bar_count) - 1);
    float width = max(pitch - 4.0, 1.0);
    float x = bars.origin.x + pitch * float(index) + (pitch - width) / 2.0;
    if (!contains_pixel(x, x + width, pixel.x, bars.device_scale)) return background;

    float segment_pitch = bars.size.y / float(segment_count);
    float bottom = bars.origin.y + bars.size.y;
    float peak = bars.peaks[index];
    if (peak > 0.05) {
        float y = bottom - segment_pitch - (bars.size.y - segment_pitch) * peak;
        if (contains_pixel(y, y + 2.0, pixel.y, bars.device_scale)) return peak_color;
    }

    // Pick the row from its unsnapped position, then check the actual snapped
    // edges. The row below also covers rounding at shared row boundaries.
    int segment = clamp(int(ceil((bottom - point.y) / segment_pitch)) - 1, 0, int(segment_count) - 1);
    float height = max(segment_pitch - 2.0, 1.0);
    float y = bottom - segment_pitch * float(segment + 1);
    if (!contains_pixel(y, y + height, pixel.y, bars.device_scale)) {
        if (segment == 0) return background;
        --segment;
        y = bottom - segment_pitch * float(segment + 1);
        if (!contains_pixel(y, y + height, pixel.y, bars.device_scale)) return background;
    }

    int active = int(round(bars.levels[index] * float(segment_count)));
    if (segment >= active) return 0x17271f;
    if (segment >= 19) return peak_color;
    if (segment >= 12) return 0x83ff9f;
    return 0x48d685;
}

kernel void bars(
    texture2d<float, access::write> luma [[texture(0)]],
    texture2d<float, access::write> chroma [[texture(1)]],
    constant BarsParameters& parameters [[buffer(0)]],
    uint2 pixel [[thread_position_in_grid]]
) {
    float2 point = (float2(pixel) + 0.5)
        * (parameters.device_size / float2(chroma.get_width(), chroma.get_height()));
    float2 origin = parameters.origin * parameters.device_scale;
    float2 device_pixel = floor(point)
        + float2(snap_edge(origin.x), snap_edge(origin.y));
    float3 rgb = color_rgb(bars_color(device_pixel, parameters));
    write_surface_pixel(luma, chroma, rgb, pixel);
}
