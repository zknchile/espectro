use super::{Impulse, Neuron, projection_scale};
use gpui::{Bounds, Pixels, Window, px};
use objc2_core_foundation::CFRetained;
use objc2_core_video::CVPixelBuffer;
use std::{
    ffi::{c_char, c_void},
    ptr::NonNull,
};

#[repr(C)]
struct Vertex {
    position: [f32; 3],
    style: u32,
}

#[repr(C)]
struct Pulse {
    previous: u32,
    start: u32,
    end: u32,
    band: u32,
    blend: f32,
    strength: f32,
}

#[repr(C)]
struct Frame {
    viewport: [f32; 2],
    yaw: [f32; 2],
    pitch: [f32; 2],
    levels: [f32; 3],
    projection_scale: f32,
}

unsafe extern "C" {
    fn espectro_brain_create(
        source: *const c_char,
        length: usize,
        neurons: *const Vertex,
        neuron_count: usize,
        edges: *const [u32; 2],
        edge_count: usize,
    ) -> *mut c_void;
    fn espectro_brain_frame(
        surface: *mut c_void,
        width: usize,
        height: usize,
        frame: &Frame,
        pulses: *const Pulse,
        pulse_count: usize,
        failed: &mut bool,
    ) -> *mut CVPixelBuffer;
    fn espectro_metal_destroy(surface: *mut c_void);
}

pub(super) struct MetalBrain {
    surface: NonNull<c_void>,
    pulses: Vec<Pulse>,
    failed: bool,
}

impl MetalBrain {
    pub(super) fn new(neurons: &[Neuron], connections: &[(usize, usize)]) -> Option<Self> {
        let vertices: Vec<_> = neurons
            .iter()
            .map(|neuron| Vertex {
                position: [neuron.position.x, neuron.position.y, neuron.position.z],
                style: neuron.band as u32 | (u32::from(neuron.surface) << 2),
            })
            .collect();
        let edges: Vec<_> = connections
            .iter()
            .map(|&(a, b)| [a as u32, b as u32])
            .collect();
        let source = concat!(
            include_str!("../../native/brain.metal"),
            "\n",
            include_str!("../../native/surface_rgb.metal")
        );
        let surface = unsafe {
            espectro_brain_create(
                source.as_ptr().cast(),
                source.len(),
                vertices.as_ptr(),
                vertices.len(),
                edges.as_ptr(),
                edges.len(),
            )
        };
        Some(Self {
            surface: NonNull::new(surface)?,
            pulses: Vec::new(),
            failed: false,
        })
    }

    pub(super) fn paint(
        &mut self,
        bounds: Bounds<Pixels>,
        window: &mut Window,
        angles: [f32; 2],
        levels: [f32; 3],
        impulses: &[Impulse],
    ) -> bool {
        if self.failed {
            return false;
        }
        // Let GPUI paint the rounded corners. Keep the projection scale and
        // center of the full canvas while presenting the surface inside them.
        let projection_scale = f32::from(projection_scale(bounds));
        let bounds = bounds.inset(px(6.0));
        let width = f32::from(bounds.size.width);
        let height = f32::from(bounds.size.height);
        if width < 1.0 || height < 1.0 {
            return true;
        }
        // The chroma plane is the size of the rendered RGB image, which keeps
        // the canvas's subpixel-thin colored lines sharp on Retina displays.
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
        };

        self.pulses.clear();
        self.pulses.extend(impulses.iter().map(|impulse| {
            let progress = impulse.progress();
            let step = progress as usize;
            Pulse {
                previous: impulse.route[step.saturating_sub(1)] as u32,
                start: impulse.route[step] as u32,
                end: impulse.route[step + 1] as u32,
                band: impulse.band as u32,
                blend: progress.fract(),
                strength: impulse.strength,
            }
        }));
        let surface = unsafe {
            espectro_brain_frame(
                self.surface.as_ptr(),
                pixel_width * 2,
                pixel_height * 2,
                &frame,
                self.pulses.as_ptr(),
                self.pulses.len(),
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
