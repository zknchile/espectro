use crate::rhythm::Rhythm;
use gpui::{Bounds, Pixels, Window};
use objc2_core_foundation::CFRetained;
use objc2_core_video::CVPixelBuffer;
use std::{
    cell::Cell,
    f32::consts::TAU,
    ffi::{CStr, c_char, c_void},
    ops::Range,
    ptr::NonNull,
    time::Instant,
};

#[derive(Clone, Copy)]
pub enum Scene {
    Tunnel,
    AppleTribute,
    Lake,
    CalmLake,
    RainForest,
    OvercastCoast,
}

impl Scene {
    fn shader(self) -> (&'static str, &'static CStr) {
        match self {
            Self::Tunnel => (include_str!("../native/tunnel.metal"), c"tunnel"),
            Self::AppleTribute => (
                include_str!("../native/apple_tribute.metal"),
                c"apple_tribute",
            ),
            Self::Lake => (include_str!("../native/lake.metal"), c"lake"),
            Self::CalmLake => (include_str!("../native/calm_lake.metal"), c"calm_lake"),
            Self::RainForest => (include_str!("../native/rain_forest.metal"), c"rain_forest"),
            Self::OvercastCoast => (
                include_str!("../native/overcast_coast.metal"),
                c"overcast_coast",
            ),
        }
    }
}

unsafe extern "C" {
    fn espectro_metal_create(
        source: *const c_char,
        length: usize,
        kernel_name: *const c_char,
        apple_tribute: bool,
        image: *const u8,
        image_length: usize,
    ) -> *mut c_void;
    fn espectro_metal_frame(
        surface: *mut c_void,
        width: usize,
        height: usize,
        parameters: &Parameters,
        reuse_unchanged: bool,
        failed: &mut bool,
    ) -> *mut CVPixelBuffer;
    fn espectro_metal_destroy(surface: *mut c_void);
}

const RIPPLE_COUNT: usize = 5;
const TRIBUTE_RIPPLE_LIFETIME: f32 = 0.95;
const TRIBUTE_RIPPLE_RADII: Range<f32> = 0.218..1.038;

#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct Ripple {
    radius: f32,
    intensity: f32,
}

#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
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

impl Parameters {
    fn set_rhythm(&mut self, rhythm: Rhythm) {
        self.bass = rhythm.bass;
        self.treble = rhythm.treble;
        self.pulse = rhythm.pulse;
    }

    fn advance_lake(&mut self, ripples: &mut Ripples, elapsed: f32, audio: Option<Rhythm>) {
        let Some(rhythm) = audio else { return };
        let attack = rhythm.pulse - self.pulse;
        let impact = if attack > 0.035 { rhythm.pulse } else { 0.0 };
        self.ripples = ripples.step(impact, elapsed, 2.7, 0.0..13.0);
        self.time = (self.time + elapsed).rem_euclid(20.0 * TAU);
        self.set_rhythm(rhythm);
    }
}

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
        let (source, kernel_name) = scene.shader();
        let image: &[u8] = match scene {
            Scene::CalmLake => include_bytes!("../native/assets/lake-mountains.webp"),
            Scene::RainForest => include_bytes!("../native/assets/forest-after-rain.webp"),
            Scene::OvercastCoast => include_bytes!("../native/assets/overcast-coast.webp"),
            _ => &[],
        };
        let renderer = unsafe {
            NonNull::new(espectro_metal_create(
                source.as_ptr().cast(),
                source.len(),
                kernel_name.as_ptr(),
                matches!(scene, Scene::AppleTribute),
                image.as_ptr(),
                image.len(),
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

    pub fn advance(&mut self, rhythm: Rhythm, audio_active: bool) -> Parameters {
        let elapsed = self.frame_elapsed();
        match self.scene {
            Scene::Tunnel => {
                let speed = 0.30 + 1.8 * rhythm.bass + 18.0 * rhythm.pulse;
                self.parameters.travel =
                    (self.parameters.travel + elapsed * speed).rem_euclid(120.0);
                self.parameters.time = (self.parameters.time + 0.45 * elapsed).rem_euclid(TAU);
            }
            Scene::AppleTribute => {
                let (displacement, impact) = self.membrane.step(rhythm, elapsed);
                self.parameters.displacement = displacement;
                self.parameters.ripples = self.ripples.step(
                    impact,
                    elapsed,
                    TRIBUTE_RIPPLE_LIFETIME,
                    TRIBUTE_RIPPLE_RADII,
                );
                self.parameters.time = (self.parameters.time + 12.0 * elapsed).rem_euclid(TAU);
            }
            Scene::CalmLake | Scene::RainForest | Scene::OvercastCoast => unreachable!(),
            Scene::Lake => {
                self.parameters.advance_lake(
                    &mut self.ripples,
                    elapsed,
                    audio_active.then_some(rhythm),
                );
                return self.parameters;
            }
        }
        self.parameters.set_rhythm(rhythm);
        self.parameters
    }

    fn frame_elapsed(&mut self) -> f32 {
        let now = Instant::now();
        let elapsed = (now - self.previous_frame).as_secs_f32().min(0.05);
        self.previous_frame = now;
        elapsed
    }

    pub fn advance_silent(&mut self) -> Parameters {
        let elapsed = self.frame_elapsed();
        self.parameters.time = (self.parameters.time + elapsed).rem_euclid(120.0 * TAU);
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
                matches!(self.scene, Scene::Lake),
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
    fn step(
        &mut self,
        impact: f32,
        elapsed: f32,
        lifetime: f32,
        radii: Range<f32>,
    ) -> [Ripple; RIPPLE_COUNT] {
        for slot in &mut self.impacts {
            if let Some(wave) = slot {
                wave.age += elapsed;
                if wave.age >= lifetime {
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
                let progress = wave.age / lifetime;
                let fade = 1.0 - progress;
                Ripple {
                    radius: radii.start + (radii.end - radii.start) * progress,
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
    fn lake_freezes_during_silence_and_resumes_existing_ripples() {
        let mut parameters = Parameters::default();
        let mut ripples = Ripples::default();
        parameters.advance_lake(&mut ripples, 0.05, None);
        assert_eq!(parameters, Parameters::default());

        let beat = Rhythm {
            bass: 0.8,
            treble: 0.5,
            pulse: 0.9,
            ..Rhythm::default()
        };
        parameters.advance_lake(&mut ripples, 0.05, Some(beat));
        let paused = parameters;
        assert!(paused.ripples[0].intensity > 0.0);
        for _ in 0..60 {
            parameters.advance_lake(&mut ripples, 0.05, None);
        }
        assert_eq!(parameters, paused);

        parameters.advance_lake(&mut ripples, 0.05, Some(beat));
        assert!(parameters.time > paused.time);
        assert!(parameters.ripples[0].radius > paused.ripples[0].radius);
        assert_eq!(parameters.ripples[1], Ripple::default());
    }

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
        let first = ripples.step(0.8, 0.016, TRIBUTE_RIPPLE_LIFETIME, TRIBUTE_RIPPLE_RADII)[0];
        assert!(first.intensity > 0.8);
        let overlapping = ripples.step(0.6, 0.3, TRIBUTE_RIPPLE_LIFETIME, TRIBUTE_RIPPLE_RADII);
        assert!(overlapping[0].radius > first.radius);
        assert!(overlapping[0].intensity < first.intensity);
        assert_eq!(overlapping[1].radius, first.radius);
        assert!(overlapping[1].intensity > 0.8);

        let tail = ripples.step(0.0, 0.66, TRIBUTE_RIPPLE_LIFETIME, TRIBUTE_RIPPLE_RADII);
        assert_eq!(tail[0].intensity, 0.0);
        assert!(tail[1].intensity > 0.0);
        assert!(
            ripples
                .step(0.0, 0.30, TRIBUTE_RIPPLE_LIFETIME, TRIBUTE_RIPPLE_RADII)
                .iter()
                .all(|ripple| ripple.intensity == 0.0)
        );
    }
}
