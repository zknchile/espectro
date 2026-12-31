use super::{
    Cloud, Connection,
    anatomy::{Mesh, Vertex},
    projection_scale,
};
use gpui::{Bounds, Pixels, Window, px};
use objc2_core_foundation::CFRetained;
use objc2_core_video::CVPixelBuffer;
use std::{
    ffi::{c_char, c_void},
    ptr::NonNull,
};

#[repr(C)]
struct Frame {
    viewport: [f32; 2],
    yaw: [f32; 2],
    pitch: [f32; 2],
    levels: [f32; 3],
    projection_scale: f32,
    phase: f32,
    discharge: f32,
    reveal: f32,
    padding: f32,
}

unsafe extern "C" {
    fn espectro_brain_create(
        source: *const c_char,
        length: usize,
        vertices: *const Vertex,
        vertex_count: usize,
        indices: *const u32,
        index_count: usize,
        links: *const Connection,
        link_count: usize,
    ) -> *mut c_void;
    fn espectro_brain_frame(
        surface: *mut c_void,
        width: usize,
        height: usize,
        frame: &Frame,
        pulses: *const Cloud,
        pulse_count: usize,
        failed: &mut bool,
    ) -> *mut CVPixelBuffer;
    fn espectro_metal_destroy(surface: *mut c_void);
}

pub(super) struct MetalBrain {
    surface: NonNull<c_void>,
    failed: bool,
}

// Keep the Metal clouds, canvas fallback and legend on the same RGB palette.
pub(super) fn shader_source() -> String {
    let [bass, mids, treble] = super::BAND_COLORS;
    format!(
        "#define BAND_COLORS {bass}, {mids}, {treble}\n{}\n{}",
        include_str!("../../native/brain.metal"),
        include_str!("../../native/surface_rgb.metal")
    )
}

impl MetalBrain {
    pub(super) fn new(mesh: &Mesh, links: &[Connection]) -> Option<Self> {
        let Mesh { vertices, indices } = mesh;
        let source = shader_source();
        let surface = unsafe {
            espectro_brain_create(
                source.as_ptr().cast(),
                source.len(),
                vertices.as_ptr(),
                vertices.len(),
                indices.as_ptr(),
                indices.len(),
                links.as_ptr(),
                links.len(),
            )
        };
        Some(Self {
            surface: NonNull::new(surface)?,
            failed: false,
        })
    }

    pub(super) fn paint(
        &mut self,
        bounds: Bounds<Pixels>,
        window: &mut Window,
        angles: [f32; 2],
        [phase, discharge, reveal]: [f32; 3],
        levels: [f32; 3],
        clouds: &[Cloud],
    ) -> bool {
        if self.failed {
            return false;
        }
        // Let GPUI paint the rounded corners. Keep the projection scale and
        // center of the full canvas while presenting the surface inside them.
        let projection_scale = f32::from(projection_scale(bounds, angles[1]));
        let bounds = bounds.inset(px(6.0));
        let width = f32::from(bounds.size.width);
        let height = f32::from(bounds.size.height);
        if width < 1.0 || height < 1.0 {
            return true;
        }
        // The chroma plane is the size of the rendered RGB image, which keeps
        // the folds sharp on Retina displays.
        let scale = (4096.0 / width)
            .min(4096.0 / height)
            .min(window.scale_factor());
        let pixel_width = ((width * scale).round() as usize).max(1);
        let pixel_height = ((height * scale).round() as usize).max(1);
        let (sin_yaw, cos_yaw) = angles[0].sin_cos();
        let (sin_pitch, cos_pitch) = angles[1].sin_cos();
        let frame = Frame {
            viewport: [width, height],
            yaw: [sin_yaw, cos_yaw],
            pitch: [sin_pitch, cos_pitch],
            levels,
            projection_scale,
            phase,
            discharge,
            reveal,
            padding: 0.0,
        };

        let surface = unsafe {
            espectro_brain_frame(
                self.surface.as_ptr(),
                pixel_width * 2,
                pixel_height * 2,
                &frame,
                clouds.as_ptr(),
                clouds.len(),
                &mut self.failed,
            )
        };
        if let Some(surface) = NonNull::new(surface) {
            // The native surface returns a retained pixel buffer whose GPU work is complete.
            let surface = unsafe { CFRetained::from_raw(surface) };
            if !self.failed {
                window.paint_surface(bounds, surface);
                return true;
            }
        }
        false
    }
}

impl Drop for MetalBrain {
    fn drop(&mut self) {
        unsafe { espectro_metal_destroy(self.surface.as_ptr()) };
    }
}
