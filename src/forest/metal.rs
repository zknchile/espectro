use super::{BASE_JUMP_HEIGHT, BEAT_JUMP_HEIGHT, PixelScene, Scroll, TILE_VARIANTS, Target, Wing};
use gpui::{Bounds, Pixels, Window};
use objc2_core_foundation::CFRetained;
use objc2_core_video::CVPixelBuffer;
use std::{
    ffi::{c_char, c_void},
    ops::Range,
    ptr::NonNull,
};

const SHADOW_SIZES: usize = ((BASE_JUMP_HEIGHT + BEAT_JUMP_HEIGHT) / 3 + 1) as usize;

#[repr(C)]
struct Rect {
    origin: [f32; 2],
    size: [f32; 2],
    color: u32,
    full_width: u32,
}

#[repr(C)]
struct Run {
    first_instance: u32,
    first_rect: u32,
    offset: [f32; 2],
}

#[repr(C)]
struct Frame {
    origin: [f32; 2],
    device_size: [f32; 2],
    device_scale: f32,
    art_scale: f32,
    art_width: f32,
    run_count: u32,
}

enum Section {
    Static(Range<u32>),
    Sun(Range<u32>),
    Tiles {
        scroll: Scroll,
        shapes: Vec<Range<u32>>,
    },
    Duck,
}

#[derive(Default)]
pub(super) struct Artwork {
    rectangles: Vec<Rect>,
    sections: Vec<Section>,
    static_start: u32,
    shadows: [Range<u32>; SHADOW_SIZES],
    walking: [Range<u32>; 4],
    wings: [Range<u32>; 4],
}

impl Artwork {
    fn new() -> Self {
        let mut artwork = Self::default();
        artwork.record(|scene| {
            scene.paint(0.0, |scene| {
                if let Target::Record(artwork) = &mut scene.target {
                    artwork.duck_poses();
                }
            });
        });
        artwork.finish_static();
        artwork
    }

    fn record(&mut self, paint: impl FnOnce(&mut PixelScene<'_>)) -> Range<u32> {
        let start = self.end();
        paint(&mut PixelScene {
            width: 0,
            scroll_fraction: 0.0,
            target: Target::Record(self),
        });
        start..self.end()
    }

    fn end(&self) -> u32 {
        self.rectangles.len() as u32
    }

    fn finish_static(&mut self) {
        let end = self.end();
        if self.static_start < end {
            self.sections.push(Section::Static(self.static_start..end));
        }
        self.static_start = end;
    }

    pub(super) fn push(&mut self, x: f32, y: f32, w: f32, h: f32, color: u32) {
        self.rectangles.push(Rect {
            origin: [x, y],
            size: [w, h],
            color,
            full_width: 0,
        });
    }

    pub(super) fn push_full_width(&mut self, y: i32, h: i32, color: u32) {
        self.rectangles.push(Rect {
            origin: [0.0, y as f32],
            size: [0.0, h as f32],
            color,
            full_width: 1,
        });
    }

    pub(super) fn sun(&mut self) {
        self.finish_static();
        let shape = self.record(|scene| scene.sun(0));
        self.sections.push(Section::Sun(shape));
        self.static_start = self.end();
    }

    pub(super) fn tiles(&mut self, scroll: Scroll, mut paint: impl FnMut(&mut Self, u32)) {
        self.finish_static();
        let shapes = (0..TILE_VARIANTS as u32)
            .map(|seed| {
                let start = self.end();
                paint(self, seed);
                start..self.end()
            })
            .collect();
        self.sections.push(Section::Tiles { scroll, shapes });
        self.static_start = self.end();
    }

    fn duck_poses(&mut self) {
        self.finish_static();
        self.shadows =
            std::array::from_fn(|index| self.record(|scene| scene.duck_shadow(index as i32 * 3)));
        self.walking = std::array::from_fn(|stride| self.record(|scene| scene.duck(stride, None)));
        self.wings = [Wing::Folded, Wing::Up, Wing::Out, Wing::Down]
            .map(|wing| self.record(|scene| scene.duck(0, Some((0, wing)))));
        self.sections.push(Section::Duck);
        self.static_start = self.end();
    }

    fn runs(
        &self,
        runs: &mut Vec<Run>,
        width: i32,
        travel: f64,
        stride: usize,
        jump: Option<(i32, Wing)>,
    ) -> u32 {
        runs.clear();
        let mut instance_count = 0;
        let mut add = |range: &Range<u32>, offset| {
            runs.push(Run {
                first_instance: instance_count,
                first_rect: range.start,
                offset,
            });
            instance_count += range.end - range.start;
        };
        for section in &self.sections {
            match section {
                Section::Static(shape) => add(shape, [0.0; 2]),
                Section::Sun(shape) => add(shape, [(width * 5 / 8) as f32, 0.0]),
                Section::Tiles { scroll, shapes } => {
                    let (fraction, tiles) = scroll.visible(travel, width);
                    for (seed, offset) in tiles {
                        add(&shapes[seed], [offset as f32 - fraction, 0.0]);
                    }
                }
                Section::Duck => {
                    let center = (width / 2) as f32;
                    let shadow = jump.map_or(0, |(lift, _)| (lift / 3) as usize);
                    add(&self.shadows[shadow], [center, 0.0]);
                    if let Some((lift, wing)) = jump {
                        add(&self.wings[wing as usize], [center, -lift as f32]);
                    } else {
                        add(&self.walking[stride], [center, 0.0]);
                    }
                }
            }
        }
        instance_count
    }
}

unsafe extern "C" {
    fn espectro_forest_create(
        source: *const c_char,
        length: usize,
        rectangles: *const Rect,
        rectangle_count: usize,
    ) -> *mut c_void;
    fn espectro_forest_frame(
        surface: *mut c_void,
        width: usize,
        height: usize,
        frame: &Frame,
        runs: *const Run,
        instance_count: u32,
        failed: &mut bool,
    ) -> *mut CVPixelBuffer;
    fn espectro_metal_destroy(surface: *mut c_void);
}

#[derive(Default)]
pub(super) enum Renderer {
    #[default]
    Pending,
    Metal(MetalForest),
    Canvas,
}

impl Renderer {
    pub(super) fn paint(
        &mut self,
        bounds: Bounds<Pixels>,
        window: &mut Window,
        width: i32,
        scale: f32,
        travel: f64,
        jump: Option<(i32, Wing)>,
    ) -> bool {
        if matches!(self, Self::Pending) {
            *self = MetalForest::new().map_or(Self::Canvas, Self::Metal);
        }
        let Self::Metal(renderer) = self else {
            return false;
        };
        let painted = renderer.paint(bounds, window, width, scale, travel, jump);
        if renderer.failed {
            *self = Self::Canvas;
        }
        painted
    }
}

pub(super) struct MetalForest {
    surface: NonNull<c_void>,
    artwork: Artwork,
    runs: Vec<Run>,
    failed: bool,
}

impl MetalForest {
    fn new() -> Option<Self> {
        let mut artwork = Artwork::new();
        let source = concat!(
            include_str!("../../native/forest.metal"),
            include_str!("../../native/surface_rgb.metal")
        );
        let surface = unsafe {
            espectro_forest_create(
                source.as_ptr().cast(),
                source.len(),
                artwork.rectangles.as_ptr(),
                artwork.rectangles.len(),
            )
        };
        let surface = NonNull::new(surface)?;
        artwork.rectangles = Vec::new();
        Some(Self {
            surface,
            artwork,
            runs: Vec::new(),
            failed: false,
        })
    }

    fn paint(
        &mut self,
        bounds: Bounds<Pixels>,
        window: &mut Window,
        width: i32,
        scale: f32,
        travel: f64,
        jump: Option<(i32, Wing)>,
    ) -> bool {
        let device_scale = window.scale_factor();
        // Match GPUI's device-pixel placement of the finished surface.
        let snap = |p: Pixels| {
            let p = f32::from(p) * device_scale;
            (p.abs() - 0.5).ceil().copysign(p)
        };
        let device_size = [
            snap(bounds.right()) - snap(bounds.left()),
            snap(bounds.bottom()) - snap(bounds.top()),
        ];
        if device_size[0] < 1.0 || device_size[1] < 1.0 {
            return false;
        }
        let resolution = 1.0_f32
            .min(4096.0 / device_size[0])
            .min(4096.0 / device_size[1]);
        let pixel_width = (device_size[0] * resolution).round().max(1.0) as usize * 2;
        let pixel_height = (device_size[1] * resolution).round().max(1.0) as usize * 2;
        let stride = (travel / 5.0) as usize % 4;
        let instance_count = self
            .artwork
            .runs(&mut self.runs, width, travel, stride, jump);
        let frame = Frame {
            origin: [f32::from(bounds.left()), f32::from(bounds.top())],
            device_size,
            device_scale,
            art_scale: scale,
            art_width: width as f32,
            run_count: self.runs.len() as u32,
        };
        let surface = unsafe {
            espectro_forest_frame(
                self.surface.as_ptr(),
                pixel_width,
                pixel_height,
                &frame,
                self.runs.as_ptr(),
                instance_count,
                &mut self.failed,
            )
        };
        if let Some(surface) = NonNull::new(surface) {
            // Core Video returns a retained buffer after Metal finishes drawing it.
            let surface = unsafe { CFRetained::from_raw(surface) };
            if !self.failed {
                window.paint_surface(bounds, surface);
                return true;
            }
        }
        false
    }
}

impl Drop for MetalForest {
    fn drop(&mut self) {
        unsafe { espectro_metal_destroy(self.surface.as_ptr()) };
    }
}
