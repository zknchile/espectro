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
    Audi,
}

impl Scene {
    fn shader(self) -> (&'static str, &'static CStr) {
        match self {
            Self::Audi => (include_str!("../native/audi.metal"), c"audi"),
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
    fn espectro_metal_background(surface: *mut c_void, bytes: *const u8, length: usize) -> bool;
    fn espectro_metal_frame(
        surface: *mut c_void,
        width: usize,
        height: usize,
        parameters: &Parameters,
        reuse_unchanged: bool,
        gpu_ms: &mut f32,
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

    fn advance_tribute(
        &mut self,
        membrane: &mut Membrane,
        waves: &mut Ripples,
        elapsed: f32,
        rhythm: Rhythm,
    ) {
        let (displacement, impact) = membrane.step(rhythm, elapsed);
        self.displacement = displacement;
        // Tribute has no camera travel. Use that uniform for one spray flag
        // per ripple slot, latched at launch even after the pulse decays.
        let mut spray = self.travel as u32;
        if impact > 0.0 {
            let slot = 1 << waves.next;
            spray &= !slot;
            if impact >= 0.62 && rhythm.bass >= 0.5 {
                spray |= slot;
            }
        }
        self.ripples = waves.step(
            impact,
            elapsed,
            TRIBUTE_RIPPLE_LIFETIME,
            TRIBUTE_RIPPLE_RADII,
        );
        for (index, wave) in self.ripples.iter().enumerate() {
            if wave.intensity == 0.0 {
                spray &= !(1 << index);
            }
        }
        self.travel = spray as f32;
        self.set_rhythm(rhythm);
    }

    fn advance_tunnel(&mut self, ripples: &mut Ripples, elapsed: f32, rhythm: Rhythm) {
        // Keep the aperture and camera slower than the flashes on the arches.
        let impact = if rhythm.pulse > self.pulse + 0.035 {
            rhythm.pulse
        } else {
            0.0
        };
        self.ripples = ripples.step(impact, elapsed, 0.82, 1.0..32.0);
        self.bass += (rhythm.bass - self.bass) * (1.0 - (-5.0 * elapsed).exp());
        self.treble = rhythm.treble;
        self.pulse = rhythm.pulse;
        let boost = 2.4 * self.bass + 15.0 * self.pulse;
        self.displacement += (boost - self.displacement) * (1.0 - (-10.0 * elapsed).exp());
        // The centerline and 30 dust planes in tunnel.metal loop every 120 units.
        self.travel = (self.travel + elapsed * (0.30 + self.displacement)).rem_euclid(120.0);
        self.time = (self.time + 0.45 * elapsed).rem_euclid(TAU);
    }

    fn advance_audi(&mut self, ripples: &mut Ripples, elapsed: f32, audio: Option<Rhythm>) {
        let rhythm = audio.unwrap_or_default();
        let impact = if rhythm.pulse > self.pulse + 0.035 {
            rhythm.pulse
        } else {
            0.0
        };
        self.ripples = ripples.step(impact, elapsed, 0.88, 0.0..1.4);
        // Smooth the wheel speed independently of the faster light pulses.
        let speed = if audio.is_some() {
            let tempo = rhythm.beat_interval.map_or(0.0, |seconds| {
                ((60.0 / seconds - 65.0) / 95.0).clamp(0.0, 1.0)
            });
            3.0 + 7.0 * tempo + 10.0 * rhythm.bass + 13.0 * rhythm.pulse
        } else {
            0.0
        };
        let response = if speed > self.displacement { 12.0 } else { 4.5 };
        self.displacement += (speed - self.displacement) * (1.0 - (-elapsed * response).exp());
        if self.displacement < 0.001 {
            self.displacement = 0.0;
        }
        self.travel = (self.travel + elapsed * self.displacement).rem_euclid(200.0 * TAU);
        self.set_rhythm(rhythm);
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

// Spend spare GPU time on native display pixels. Leave part of the 16.67 ms
// frame for window composition. Slow recovery avoids cycling between sizes.
#[derive(Clone, Copy, Default)]
struct RenderBudget {
    reduction: usize,
    pressure: u8,
    samples: u8,
    total_ms: f32,
    settling: u8,
}

impl RenderBudget {
    const WIDTHS: [usize; 10] = [4096, 3840, 3520, 3200, 2880, 2560, 2240, 1920, 1600, 1280];

    // Avoid repeated pool reallocations at startup while the tunnel GPU
    // timings settle. The usual recovery path still reaches native resolution.
    fn tunnel_start() -> Self {
        Self {
            reduction: Self::WIDTHS.iter().position(|&w| w == 2560).unwrap(),
            ..Self::default()
        }
    }

    fn dimensions(self, width: f32, height: f32, device_scale: f32) -> (usize, usize) {
        let factor = Self::WIDTHS[self.reduction] as f32 / 1280.0;
        let scale = (1280.0 * factor / width)
            .min(800.0 * factor / height)
            .min(device_scale);
        // The two chroma dimensions are half the luminance dimensions.
        let even = |v: f32| ((v * scale / 2.0).round() as usize).max(1) * 2;
        (even(width), even(height))
    }

    fn observe(&mut self, gpu_ms: f32) {
        if gpu_ms == 0.0 {
            return;
        }
        // Pool allocation and the last frame at the previous size can skew
        // the first few measurements after a change.
        if self.settling > 0 {
            self.settling -= 1;
            return;
        }
        // A negative value means the previous command was still in flight.
        let busy = gpu_ms < 0.0;
        if busy || gpu_ms > 12.0 {
            self.pressure += if busy { 3 } else { 2 };
            if self.pressure >= 6 {
                *self = Self {
                    reduction: (self.reduction + 1).min(Self::WIDTHS.len() - 1),
                    settling: 6,
                    ..Self::default()
                };
                return;
            }
        } else {
            self.pressure = self.pressure.saturating_sub(2);
        }
        if self.reduction == 0 {
            return;
        }

        // Estimate the next tier's cost by pixel count over a two-second
        // window. Isolated spikes shouldn't prevent recovery indefinitely.
        self.samples += 1;
        self.total_ms += if busy { 16.67 } else { gpu_ms };
        if self.samples == 120 {
            let ratio =
                Self::WIDTHS[self.reduction - 1] as f32 / Self::WIDTHS[self.reduction] as f32;
            if self.pressure == 0 && self.total_ms / 120.0 * ratio * ratio < 8.5 {
                self.reduction -= 1;
                self.settling = 6;
            }
            self.total_ms = 0.0;
            self.samples = 0;
        }
    }
}

pub struct MetalScene {
    budget: Cell<RenderBudget>,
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
            Scene::Audi => include_bytes!("../native/assets/audi-q3.png"),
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
        if matches!(scene, Scene::Audi) {
            let background = include_bytes!("../native/assets/audi-andes.png");
            unsafe {
                if !espectro_metal_background(
                    renderer.as_ptr(),
                    background.as_ptr(),
                    background.len(),
                ) {
                    espectro_metal_destroy(renderer.as_ptr());
                    return None;
                }
            }
        }
        Some(Self {
            scene,
            renderer,
            budget: Cell::new(if matches!(scene, Scene::Tunnel) {
                RenderBudget::tunnel_start()
            } else {
                RenderBudget::default()
            }),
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
            Scene::Audi => {
                self.parameters.advance_audi(
                    &mut self.ripples,
                    elapsed,
                    audio_active.then_some(rhythm),
                );
                return self.parameters;
            }
            Scene::Tunnel => {
                self.parameters
                    .advance_tunnel(&mut self.ripples, elapsed, rhythm);
                return self.parameters;
            }
            Scene::AppleTribute => {
                self.parameters.advance_tribute(
                    &mut self.membrane,
                    &mut self.ripples,
                    elapsed,
                    rhythm,
                );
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
        let mut budget = self.budget.get();
        let (width, height) = budget.dimensions(width, height, window.scale_factor());
        let mut gpu_ms = 0.0;
        let mut failed = false;
        let surface = unsafe {
            espectro_metal_frame(
                self.renderer.as_ptr(),
                width,
                height,
                &parameters,
                matches!(self.scene, Scene::Lake | Scene::Audi),
                &mut gpu_ms,
                &mut failed,
            )
        };
        budget.observe(gpu_ms);
        self.budget.set(budget);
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
    fn tribute_spray_requires_a_strong_bass_attack_and_expires() {
        for (pulse, bass, triggered) in [(0.48, 0.9, false), (0.9, 0.2, false), (0.9, 0.7, true)] {
            let mut p = Parameters::default();
            let mut m = Membrane::default();
            let mut waves = Ripples::default();
            let beat = Rhythm {
                pulse,
                bass,
                ..Default::default()
            };
            p.advance_tribute(&mut m, &mut waves, 1.0 / 60.0, beat);
            assert!(p.ripples[0].intensity > 0.0);
            assert_eq!(p.travel > 0.0, triggered);
            for _ in 0..12 {
                p.advance_tribute(&mut m, &mut waves, 1.0 / 60.0, beat);
            }
            assert_eq!(waves.next, 1);
            assert_eq!(p.travel > 0.0, triggered);
            for _ in 0..60 {
                p.advance_tribute(&mut m, &mut waves, 1.0 / 60.0, Rhythm::default());
            }
            assert_eq!(p.travel, 0.0);
        }
    }

    #[test]
    fn tunnel_starts_with_headroom_and_can_recover_native_resolution() {
        let mut budget = RenderBudget::tunnel_start();
        assert_eq!(budget.dimensions(1920.0, 1080.0, 2.0), (2560, 1440));
        assert_eq!(budget.dimensions(960.0, 540.0, 2.0), (1920, 1080));
        for _ in 0..630 {
            budget.observe(4.0);
        }
        assert_eq!(budget.dimensions(1920.0, 1080.0, 2.0), (3840, 2160));
        assert_eq!(budget.reduction, 0);
    }

    #[test]
    fn tunnel_pulse_moves_down_the_shaft_and_fades_to_idle_drift() {
        let mut p = Parameters::default();
        let mut waves = Ripples::default();
        let rhythm = Rhythm {
            bass: 1.0,
            pulse: 1.0,
            treble: 0.6,
            ..Default::default()
        };
        p.advance_tunnel(&mut waves, 0.02, rhythm);
        assert!(p.bass > 0.0 && p.bass < 0.2);
        assert_eq!(p.treble, 0.6);
        assert!(p.travel > 0.30 * 0.02);
        let first = p.ripples[0];
        p.advance_tunnel(&mut waves, 0.02, rhythm);
        assert!(p.ripples[0].radius > first.radius);
        assert!(p.ripples[0].intensity < first.intensity);
        assert_eq!(p.ripples[1], Ripple::default());
        for _ in 0..120 {
            p.advance_tunnel(&mut waves, 0.02, Rhythm::default());
        }
        assert_eq!(p.ripples, [Ripple::default(); RIPPLE_COUNT]);
        assert!(p.displacement < 0.001);
        let before = p.travel;
        p.advance_tunnel(&mut waves, 0.02, Rhythm::default());
        assert!((p.travel - before - 0.006).abs() < 0.0001);
    }

    #[test]
    fn resolution_tracks_gpu_time_without_upscaling_or_dropping_below_legacy_size() {
        let mut budget = RenderBudget::default();
        assert_eq!(budget.dimensions(800.0, 500.0, 1.0), (800, 500));
        assert_eq!(budget.dimensions(1800.0, 1125.0, 2.0), (3600, 2250));
        assert_eq!(budget.dimensions(2048.0, 1280.0, 2.0), (4096, 2560));
        assert_eq!(budget.dimensions(2016.0, 1112.0, 2.0), (4032, 2224));
        assert_eq!(budget.dimensions(600.0, 1200.0, 2.0), (1200, 2400));
        budget.observe(13.0);
        for _ in 0..200 {
            budget.observe(0.0);
        }
        assert_eq!(budget.reduction, 0);
        let mut budget = RenderBudget::default();
        for _ in 0..81 {
            budget.observe(13.0);
        }
        assert_eq!(budget.dimensions(1800.0, 1125.0, 2.0), (1280, 800));
        for _ in 0..119 {
            budget.observe(4.0);
        }
        assert_eq!(budget.reduction, 9);
        budget.observe(4.0);
        assert_eq!(budget.reduction, 8);
        for _ in 0..1014 {
            budget.observe(3.0);
        }
        assert_eq!(budget.reduction, 0);
        budget.observe(-1.0);
        budget.observe(-1.0);
        assert_eq!(budget.reduction, 1);
    }

    #[test]
    fn resizing_does_not_cascade_through_resolution_tiers() {
        let mut budget = RenderBudget::default();
        for _ in 0..3 {
            budget.observe(13.0);
        }
        for _ in 0..6 {
            budget.observe(-1.0);
        }
        assert_eq!(budget.reduction, 1);
        for _ in 0..120 {
            budget.observe(6.0);
        }
        assert_eq!(budget.reduction, 0);
    }

    #[test]
    fn recovery_tolerates_an_isolated_spike_but_keeps_margin_for_composition() {
        let mut budget = RenderBudget {
            reduction: 1,
            ..Default::default()
        };
        for _ in 0..120 {
            budget.observe(8.0);
        }
        assert_eq!(budget.reduction, 1);
        budget.observe(12.0);
        for _ in 0..119 {
            budget.observe(6.0);
        }
        assert_eq!(budget.reduction, 0);
    }

    #[test]
    fn audi_travels_further_at_a_faster_tempo_with_equal_bass() {
        let distance = |interval| {
            let mut p = Parameters::default();
            let mut waves = Ripples::default();
            let audio = Rhythm {
                bass: 0.5,
                beat_interval: Some(interval),
                ..Default::default()
            };
            for _ in 0..60 {
                p.advance_audi(&mut waves, 1.0 / 60.0, Some(audio));
            }
            p.travel
        };
        assert!(distance(0.4) > distance(0.8));
    }

    #[test]
    fn audi_accelerates_on_bass_and_coasts_to_rest() {
        let mut p = Parameters::default();
        let mut waves = Ripples::default();
        p.advance_audi(&mut waves, 0.05, Some(Rhythm::default()));
        let slow = p.travel;
        let beat = Rhythm {
            bass: 1.0,
            pulse: 0.9,
            treble: 0.4,
            ..Default::default()
        };
        p.advance_audi(&mut waves, 0.05, Some(beat));
        assert!(p.travel > 2.0 * slow && p.ripples[0].intensity > 0.0);
        p.advance_audi(&mut waves, 0.05, Some(beat));
        assert!(p.ripples[0].radius > 0.0 && p.ripples[1].intensity == 0.0);
        for _ in 0..50 {
            p.advance_audi(&mut waves, 0.05, None);
        }
        let parked = p;
        p.advance_audi(&mut waves, 0.05, None);
        assert_eq!(p, parked);
        assert_eq!(p.pulse, 0.0);
        assert_eq!(p.ripples[0].intensity, 0.0);
    }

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
