use crate::rhythm::Rhythm;
use gpui::{Bounds, Pixels, Window};
use objc2_core_foundation::CFRetained;
use objc2_core_video::CVPixelBuffer;
use std::{
    cell::Cell,
    f32::consts::TAU,
    ffi::{c_char, c_void},
    ptr::NonNull,
    time::Instant,
};

#[derive(Clone, Copy)]
pub enum Scene {
    Tunnel,
    AppleTribute,
}

impl Scene {
    fn shader(self) -> &'static str {
        match self {
            Self::Tunnel => include_str!("../native/tunnel.metal"),
            Self::AppleTribute => include_str!("../native/apple_tribute.metal"),
        }
    }
}

unsafe extern "C" {
    fn espectro_metal_create(
        source: *const c_char,
        length: usize,
        apple_tribute: bool,
    ) -> *mut c_void;
    fn espectro_metal_frame(
        surface: *mut c_void,
        width: usize,
        height: usize,
        parameters: &Parameters,
        failed: &mut bool,
    ) -> *mut CVPixelBuffer;
    fn espectro_metal_destroy(surface: *mut c_void);
}

const RIPPLE_COUNT: usize = 5;
const RIPPLE_LIFETIME: f32 = 0.95;

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Ripple {
    radius: f32,
    intensity: f32,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct Parameters {
    travel: f32,
    time: f32,
    bass: f32,
    treble: f32,
    pulse: f32,
    displacement: f32,
    ripples: [Ripple; RIPPLE_COUNT],
}

const _: () = assert!(std::mem::size_of::<Parameters>() == 64);

pub struct MetalScene {
    scene: Scene,
    renderer: NonNull<c_void>,
    failed: Cell<bool>,
    previous_frame: Instant,
    parameters: Parameters,
    membrane: Membrane,
    ripples: Ripples,
}

impl MetalScene {
    pub fn new(scene: Scene) -> Option<Self> {
        let source = scene.shader();
        let renderer = unsafe {
            NonNull::new(espectro_metal_create(
                source.as_ptr().cast(),
                source.len(),
                matches!(scene, Scene::AppleTribute),
            ))?
        };
        Some(Self {
            scene,
            renderer,
            failed: Cell::new(false),
            previous_frame: Instant::now(),
            parameters: Parameters::default(),
            membrane: Membrane::default(),
            ripples: Ripples::default(),
        })
    }

    pub fn advance(&mut self, rhythm: Rhythm) -> Parameters {
        let now = Instant::now();
        let elapsed = (now - self.previous_frame).as_secs_f32().min(0.05);
        self.previous_frame = now;
        match self.scene {
            Scene::Tunnel => {
                self.parameters.travel = (self.parameters.travel
                    + elapsed * (0.30 + 1.8 * rhythm.bass + 6.0 * rhythm.pulse))
                    .rem_euclid(120.0);
                self.parameters.time = (self.parameters.time + 0.45 * elapsed).rem_euclid(TAU);
            }
            Scene::AppleTribute => {
                let (displacement, impact) = self.membrane.step(rhythm, elapsed);
                self.parameters.displacement = displacement;
                self.parameters.ripples = self.ripples.step(impact, elapsed);
                self.parameters.time = (self.parameters.time + 12.0 * elapsed).rem_euclid(TAU);
            }
        }
        self.parameters.bass = rhythm.bass;
        self.parameters.treble = rhythm.treble;
        self.parameters.pulse = rhythm.pulse;
        self.parameters
    }

    pub fn failed(&self) -> bool {
        self.failed.get()
    }

    pub fn paint(&self, bounds: Bounds<Pixels>, parameters: Parameters, window: &mut Window) {
        let width = f32::from(bounds.size.width);
        let height = f32::from(bounds.size.height);
        if width < 2.0 || height < 2.0 {
            return;
        }
        // Preserve aspect ratio and cap the number of pixels when the window grows.
        let scale = (1280.0 / width)
            .min(800.0 / height)
            .min(window.scale_factor());
        let width = ((width * scale / 2.0).round() as usize).max(1) * 2;
        let height = ((height * scale / 2.0).round() as usize).max(1) * 2;
        let mut failed = false;
        let surface = unsafe {
            espectro_metal_frame(
                self.renderer.as_ptr(),
                width,
                height,
                &parameters,
                &mut failed,
            )
        };
        if let Some(surface) = NonNull::new(surface) {
            // The bridge returns an owned pixel buffer after Metal finishes writing it.
            window.paint_surface(bounds, unsafe { CFRetained::from_raw(surface) });
        }
        self.failed.set(failed);
    }
}

impl Drop for MetalScene {
    fn drop(&mut self) {
        unsafe { espectro_metal_destroy(self.renderer.as_ptr()) };
    }
}

#[derive(Default)]
struct Membrane {
    position: f32,
    velocity: f32,
    previous_pulse: f32,
    pending_impact: f32,
}

impl Membrane {
    fn step(&mut self, rhythm: Rhythm, elapsed: f32) -> (f32, f32) {
        // A fresh bass attack pushes the cone. Damping brings it back to rest.
        let attack = (rhythm.pulse - self.previous_pulse).max(0.0);
        self.previous_pulse = rhythm.pulse;
        self.velocity += 24.0 * attack;
        if attack > 0.035 {
            self.pending_impact = self.pending_impact.max(attack);
        }
        let previous_position = self.position;
        let resting_position = 0.18 * rhythm.bass;
        let substeps = (elapsed / 0.004).ceil().max(1.0) as usize;
        let dt = elapsed / substeps as f32;
        for _ in 0..substeps {
            let acceleration = 950.0 * (resting_position - self.position) - 15.0 * self.velocity;
            self.velocity += acceleration * dt;
            self.position += self.velocity * dt;
        }
        let impact = if self.position > previous_position.max(0.0) {
            std::mem::take(&mut self.pending_impact)
        } else {
            0.0
        };
        (self.position.clamp(-0.75, 0.95), impact)
    }
}

#[derive(Clone, Copy)]
struct Impact {
    age: f32,
    strength: f32,
}

#[derive(Default)]
struct Ripples {
    impacts: [Option<Impact>; RIPPLE_COUNT],
    next: usize,
}

impl Ripples {
    fn step(&mut self, impact: f32, elapsed: f32) -> [Ripple; RIPPLE_COUNT] {
        for slot in &mut self.impacts {
            if let Some(wave) = slot {
                wave.age += elapsed;
                if wave.age >= RIPPLE_LIFETIME {
                    *slot = None;
                }
            }
        }
        if impact > 0.0 {
            self.impacts[self.next] = Some(Impact {
                age: 0.0,
                strength: 0.36 + 0.64 * impact.sqrt(),
            });
            self.next = (self.next + 1) % RIPPLE_COUNT;
        }
        self.impacts.map(|slot| {
            slot.map_or(Ripple::default(), |wave| {
                let progress = wave.age / RIPPLE_LIFETIME;
                let fade = 1.0 - progress;
                Ripple {
                    radius: 0.218 + 0.82 * progress,
                    intensity: wave.strength * fade * fade.sqrt(),
                }
            })
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bass_impulse_pushes_membrane_out_then_it_rebounds_and_settles() {
        let mut membrane = Membrane::default();
        let quiet = Rhythm::default();
        assert_eq!(membrane.step(quiet, 0.016), (0.0, 0.0));
        let (first, impact) = membrane.step(
            Rhythm {
                bass: 0.9,
                pulse: 1.0,
                ..quiet
            },
            0.016,
        );
        assert!(first > 0.2);
        assert_eq!(impact, 1.0);

        let mut rebounded = false;
        let mut last = first;
        for _ in 0..65 {
            let (displacement, impact) = membrane.step(quiet, 0.016);
            assert_eq!(impact, 0.0);
            last = displacement;
            rebounded |= last < -0.1;
        }
        assert!(rebounded);
        assert!(last.abs() < 0.002);
    }

    #[test]
    fn ripples_expand_fade_overlap_and_expire_independently() {
        let mut ripples = Ripples::default();
        let first = ripples.step(0.8, 0.016)[0];
        assert!(first.intensity > 0.8);
        let overlapping = ripples.step(0.6, 0.3);
        assert!(overlapping[0].radius > first.radius);
        assert!(overlapping[0].intensity < first.intensity);
        assert_eq!(overlapping[1].radius, first.radius);
        assert!(overlapping[1].intensity > 0.8);

        let tail = ripples.step(0.0, 0.66);
        assert_eq!(tail[0].intensity, 0.0);
        assert!(tail[1].intensity > 0.0);
        assert!(
            ripples
                .step(0.0, 0.30)
                .iter()
                .all(|ripple| ripple.intensity == 0.0)
        );
    }
}
