use crate::spectrum::BAR_COUNT;
use gpui::{Bounds, Pixels, Window, fill, point, px, rgb, size};
use objc2_core_foundation::CFRetained;
use objc2_core_video::CVPixelBuffer;
use std::{
    ffi::{c_char, c_void},
    ptr::NonNull,
};

pub const BACKGROUND: u32 = 0x101c15;
const SEGMENTS: usize = 24;

#[repr(C)]
struct Parameters {
    origin: [f32; 2],
    size: [f32; 2],
    device_size: [f32; 2],
    device_scale: f32,
    padding: f32,
    levels: [f32; BAR_COUNT],
    peaks: [f32; BAR_COUNT],
}

const _: () = assert!(std::mem::size_of::<Parameters>() == 288);

unsafe extern "C" {
    fn espectro_metal_create(
        source: *const c_char,
        length: usize,
        kernel: *const c_char,
        apple_tribute: bool,
        image: *const u8,
        image_length: usize,
    ) -> *mut c_void;
    fn espectro_bars_frame(
        surface: *mut c_void,
        width: usize,
        height: usize,
        parameters: &Parameters,
        failed: &mut bool,
    ) -> *mut CVPixelBuffer;
    fn espectro_metal_destroy(surface: *mut c_void);
}

#[derive(Default)]
pub enum Bars {
    #[default]
    Pending,
    Metal(MetalBars),
    Canvas,
}

impl Bars {
    pub fn paint(
        &mut self,
        bounds: Bounds<Pixels>,
        window: &mut Window,
        levels: &[f32; BAR_COUNT],
        peaks: &[f32; BAR_COUNT],
    ) {
        // Below this size the original minimum-width quads may overlap.
        let width = f32::from(bounds.size.width);
        let height = f32::from(bounds.size.height);
        if width <= 0.0 || height <= 0.0 {
            return;
        }
        if width >= 5.0 * BAR_COUNT as f32 && height >= 3.0 * SEGMENTS as f32 {
            if matches!(self, Self::Pending) {
                *self = MetalBars::new().map_or(Self::Canvas, Self::Metal);
            }
            if let Self::Metal(renderer) = self {
                if renderer.paint(bounds, window, levels, peaks) {
                    return;
                }
                if renderer.failed {
                    *self = Self::Canvas;
                }
            }
        }
        paint_canvas(bounds, window, levels, peaks);
    }
}

pub struct MetalBars {
    surface: NonNull<c_void>,
    failed: bool,
}

impl MetalBars {
    fn new() -> Option<Self> {
        let shader = concat!(
            include_str!("../native/surface_rgb.metal"),
            "\n",
            include_str!("../native/bars.metal")
        );
        let surface = unsafe {
            espectro_metal_create(
                shader.as_ptr().cast(),
                shader.len(),
                c"bars".as_ptr(),
                false,
                std::ptr::null(),
                0,
            )
        };
        Some(Self {
            surface: NonNull::new(surface)?,
            failed: false,
        })
    }

    fn paint(
        &mut self,
        bounds: Bounds<Pixels>,
        window: &mut Window,
        levels: &[f32; BAR_COUNT],
        peaks: &[f32; BAR_COUNT],
    ) -> bool {
        let device_scale = window.scale_factor();
        let snap = |point: Pixels| {
            let value = f32::from(point) * device_scale;
            (value.abs() - 0.5).ceil().copysign(value)
        };
        let device_size = [
            snap(bounds.right()) - snap(bounds.left()),
            snap(bounds.bottom()) - snap(bounds.top()),
        ];
        let scale = 1.0_f32
            .min(4096.0 / device_size[0])
            .min(4096.0 / device_size[1]);
        let width = (device_size[0] * scale).round().max(1.0) as usize * 2;
        let height = (device_size[1] * scale).round().max(1.0) as usize * 2;
        let parameters = Parameters {
            origin: [f32::from(bounds.left()), f32::from(bounds.top())],
            size: [f32::from(bounds.size.width), f32::from(bounds.size.height)],
            device_size,
            device_scale,
            padding: 0.0,
            levels: *levels,
            peaks: *peaks,
        };
        let result = unsafe {
            espectro_bars_frame(
                self.surface.as_ptr(),
                width,
                height,
                &parameters,
                &mut self.failed,
            )
        };
        if let Some(result) = NonNull::new(result) {
            // The native renderer retains the output once Metal has finished writing it.
            let result = unsafe { CFRetained::from_raw(result) };
            if !self.failed {
                window.paint_surface(bounds, result);
                return true;
            }
        }
        false
    }
}

impl Drop for MetalBars {
    fn drop(&mut self) {
        unsafe { espectro_metal_destroy(self.surface.as_ptr()) };
    }
}

fn paint_canvas(
    bounds: Bounds<Pixels>,
    window: &mut Window,
    levels: &[f32; BAR_COUNT],
    peaks: &[f32; BAR_COUNT],
) {
    let pitch = bounds.size.width / BAR_COUNT as f32;
    let bar_width = (pitch - px(4.0)).max(px(1.0));
    let segment_pitch = bounds.size.height / SEGMENTS as f32;
    let segment_height = (segment_pitch - px(2.0)).max(px(1.0));

    for (index, (&level, &peak)) in levels.iter().zip(peaks).enumerate() {
        let x = bounds.origin.x + pitch * index as f32 + (pitch - bar_width) / 2.0;
        let bottom = bounds.origin.y + bounds.size.height;
        let active = (level * SEGMENTS as f32).round() as usize;
        for segment in 0..SEGMENTS {
            let y = bottom - segment_pitch * (segment + 1) as f32;
            let color = if segment >= active {
                0x17271f
            } else if segment >= 19 {
                0xe3f98a
            } else if segment >= 12 {
                0x83ff9f
            } else {
                0x48d685
            };
            window.paint_quad(fill(
                Bounds::new(point(x, y), size(bar_width, segment_height)),
                rgb(color),
            ));
        }
        if peak > 0.05 {
            let y = bottom - segment_pitch - (bounds.size.height - segment_pitch) * peak;
            window.paint_quad(fill(
                Bounds::new(point(x, y), size(bar_width, px(2.0))),
                rgb(0xe3f98a),
            ));
        }
    }
}
