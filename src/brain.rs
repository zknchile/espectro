use crate::{rhythm::Rhythm, spectrum::BAR_COUNT};
use gpui::{Bounds, BoxShadow, Pixels, Point, Window, point, px, rgb};
use std::{f32::consts::TAU, time::Instant};

mod anatomy;
use anatomy::Mesh;
mod metal;
use metal::MetalBrain;

pub const BACKGROUND: u32 = 0x080b18;
pub const BAND_COLORS: [u32; 3] = [0xffb43d, 0x36ffaf, 0xff61e6];

fn projection_scale(bounds: Bounds<Pixels>, pitch: f32) -> Pixels {
    (bounds.size.width * 0.26).min(bounds.size.height * (0.39 - 0.10 * pitch.sin().abs()))
}

const MAX_CLOUDS: usize = 48;
const ROUTE_LENGTH: usize = 8;
const ROTATION_PERIOD: f32 = 24.0;

#[repr(C)]
#[derive(Clone, Copy)]
struct Position {
    x: f32,
    y: f32,
    z: f32,
}

impl Position {
    fn delta(self, other: Self) -> Self {
        Self {
            x: self.x - other.x,
            y: self.y - other.y,
            z: self.z - other.z,
        }
    }

    fn mix(self, other: Self, t: f32) -> Self {
        let d = other.delta(self);
        Self {
            x: self.x + d.x * t,
            y: self.y + d.y * t,
            z: self.z + d.z * t,
        }
    }

    fn distance_squared(self, other: Self) -> f32 {
        (self.x - other.x).powi(2) + (self.y - other.y).powi(2) + (self.z - other.z).powi(2)
    }
}

struct Neuron {
    position: Position,
    band: usize,
    neighbors: Vec<usize>,
}

impl Neuron {
    fn new(position: Position) -> Self {
        let band = if position.y > 0.32 {
            2
        } else if position.y > -0.23 {
            1
        } else {
            0
        };
        Self {
            position,
            band,
            neighbors: Vec::new(),
        }
    }
}

struct Impulse {
    route: [usize; ROUTE_LENGTH],
    length: usize,
    band: usize,
    strength: f32,
    age: f32,
}

impl Impulse {
    fn progress(&self) -> f32 {
        self.age * [5.0, 6.5, 8.0][self.band]
    }

    fn cloud(&self, neurons: &[Neuron]) -> Cloud {
        let progress = self.progress();
        let step = progress as usize;
        let phase = progress / (self.length - 1) as f32;
        let at = |i: usize| neurons[self.route[i.min(self.length - 1)]].position;
        // A quadratic spline rounds turns without overshooting the tissue.
        let t = progress.fract();
        let a = at(step.saturating_sub(1)).mix(at(step), 0.5);
        let b = at(step).mix(at(step + 1), 0.5);
        let center = a.mix(at(step), t).mix(at(step).mix(b, t), t);
        let attack = (phase * 7.).min(1.);
        let release = (1. - phase * phase).max(0.);
        Cloud {
            center,
            band: self.band as u32,
            radius: [0.295, 0.25, 0.22][self.band] * (0.74 + 0.46 * self.strength + 0.52 * phase),
            intensity: (0.55 + 1.9 * self.strength) * attack * release * release,
        }
    }
}

#[repr(C)]
struct Cloud {
    center: Position,
    band: u32,
    radius: f32,
    intensity: f32,
}

// A sparse inner layer derived from the same mesh samples as the activity clouds.
// Kinds are local fiber, cross-hemisphere fiber, luminous endpoint and branch.
#[repr(C)]
struct Connection {
    start: Position,
    end: Position,
    band: u32,
    kind: u32,
    parent: u32,
}

fn connections(neurons: &[Neuron]) -> Vec<Connection> {
    let mut nodes: Vec<Position> = Vec::new();
    let mut links = Vec::new();
    for neuron in neurons {
        let p = neuron.position;
        if p.x.abs() < 0.21 || p.y < -0.68 {
            continue;
        }
        let inner = Position {
            x: p.x * 0.82,
            y: p.y * 0.79,
            z: p.z * 0.81,
        };
        if nodes
            .iter()
            .all(|&q| q.distance_squared(inner) > 0.23 * 0.23)
        {
            nodes.push(inner);
            links.push(Connection {
                start: inner,
                end: inner,
                band: neuron.band as u32,
                kind: 2,
                parent: 0,
            });
        }
    }
    for (i, &start) in nodes.iter().enumerate() {
        let mut near: Vec<_> = nodes
            .iter()
            .enumerate()
            .filter(|&(j, p)| i != j && p.x * start.x > 0.0)
            .collect();
        near.sort_unstable_by(|a, b| {
            start
                .distance_squared(*a.1)
                .total_cmp(&start.distance_squared(*b.1))
        });
        for (j, &end) in near.into_iter().take(4) {
            if i < j && start.distance_squared(end) < 0.52 * 0.52 {
                links.push(Connection {
                    start,
                    end,
                    band: links[i].band,
                    kind: 0,
                    parent: 0,
                });
            }
        }
    }
    // Two rows of paired sites from back to front, independent of mesh order.
    for i in 0..12 {
        let nearest = |x: f32| {
            let target = Position {
                x,
                y: if i % 2 == 0 { -0.15 } else { 0.39 },
                z: (i / 2) as f32 * 0.31 - 0.78,
            };
            nodes.iter().filter(|p| p.x * x > 0.21).min_by(|a, b| {
                target
                    .distance_squared(**a)
                    .total_cmp(&target.distance_squared(**b))
            })
        };
        if let (Some(&start), Some(&end)) = (nearest(-0.69), nearest(0.69)) {
            links.push(Connection {
                start,
                end,
                band: i % 3,
                kind: 1,
                parent: 0,
            });
        }
    }
    // The direction of each bridge matches the alternating travel in network_vertex.
    // Record the source index so all three children inherit its arrival time.
    for parent in 0..links.len() {
        let bridge = &links[parent];
        if bridge.kind != 1 {
            continue;
        }
        let start = if parent % 2 == 1 {
            bridge.end
        } else {
            bridge.start
        };
        let band = bridge.band;
        let mut nearby: Vec<_> = nodes
            .iter()
            .copied()
            .filter(|p| p.x * start.x > 0.0 && p.distance_squared(start) > 0.0)
            .collect();
        nearby.sort_unstable_by(|a, b| {
            a.distance_squared(start)
                .total_cmp(&b.distance_squared(start))
        });
        for end in nearby.into_iter().take(3) {
            links.push(Connection {
                start,
                end,
                band,
                kind: 3,
                parent: parent as u32,
            });
        }
    }
    links
}

pub struct Brain {
    metal: Option<MetalBrain>,
    neurons: Vec<Neuron>,
    clouds: Vec<Cloud>,
    origins: [Vec<usize>; 3],
    impulses: Vec<Impulse>,
    levels: [f32; 3],
    cooldown: [f32; 3],
    previous_pulse: f32,
    random: u32,
    previous_frame: Instant,
    discharge: f32,
    reveal: f32,
    phase: f32,
    yaw: f32,
    pitch: f32,
}

impl Brain {
    #[cfg(test)]
    fn new() -> Self {
        Self::from_mesh(&Mesh::new())
    }

    fn from_mesh(mesh: &Mesh) -> Self {
        let mut brain = Self {
            metal: None,
            neurons: neurons(mesh),
            clouds: Vec::with_capacity(MAX_CLOUDS),
            origins: Default::default(),
            impulses: Vec::new(),
            levels: [0.0; 3],
            cooldown: [0.0; 3],
            previous_pulse: 0.0,
            random: 8101,
            previous_frame: Instant::now(),
            discharge: 0.0,
            reveal: 0.0,
            phase: 0.0,
            yaw: 4.48,
            pitch: 0.11,
        };
        brain.connect_neighbors();
        for (index, neuron) in brain.neurons.iter().enumerate() {
            if !neuron.neighbors.is_empty() {
                brain.origins[neuron.band].push(index);
            }
        }
        brain
    }

    pub fn with_metal() -> Self {
        let mesh = Mesh::new();
        let mut brain = Self::from_mesh(&mesh);
        brain.metal = MetalBrain::new(&mesh, &connections(&brain.neurons));
        brain
    }

    fn connect_neighbors(&mut self) {
        for a in 0..self.neurons.len() {
            let mut nearest = [(f32::INFINITY, 0); 4];
            let position = self.neurons[a].position;
            for (b, neuron) in self.neurons.iter().enumerate() {
                if a == b {
                    continue;
                }
                let distance = position.distance_squared(neuron.position);
                let index = nearest.partition_point(|pair| pair.0 < distance);
                if index < nearest.len() {
                    nearest.copy_within(index..3, index + 1);
                    nearest[index] = (distance, b);
                }
            }
            let count = if a % 5 == 0 { 4 } else { 3 };
            for &(_, b) in &nearest[..count] {
                self.connect(a, b);
            }
        }
    }

    fn connect(&mut self, a: usize, b: usize) {
        if !self.neurons[a].neighbors.contains(&b) {
            self.neurons[a].neighbors.push(b);
            self.neurons[b].neighbors.push(a);
        }
    }

    pub fn rotate(&mut self, delta: Point<Pixels>) {
        self.yaw = (self.yaw + f32::from(delta.x) * 0.009).rem_euclid(TAU);
        self.pitch = (self.pitch + f32::from(delta.y) * 0.009).clamp(-1.2, 1.2);
    }

    pub fn advance(
        &mut self,
        spectrum: &[f32; BAR_COUNT],
        rhythm: Rhythm,
        active: bool,
        dragging: bool,
    ) {
        let now = Instant::now();
        let elapsed = (now - self.previous_frame).as_secs_f32().min(0.05);
        self.previous_frame = now;
        self.phase = (self.phase + elapsed * TAU / ROTATION_PERIOD).rem_euclid(TAU);
        if !dragging {
            self.yaw = (self.yaw + elapsed * TAU / ROTATION_PERIOD).rem_euclid(TAU);
        }
        self.step(
            if active {
                band_levels(spectrum)
            } else {
                [0.0; 3]
            },
            rhythm,
            active,
            elapsed,
        );
    }

    fn step(&mut self, target: [f32; 3], rhythm: Rhythm, active: bool, elapsed: f32) {
        self.impulses.retain_mut(|impulse| {
            impulse.age += elapsed;
            impulse.progress() < (impulse.length - 1) as f32
        });
        let pulse = if active { rhythm.pulse } else { 0.0 };
        let beat = pulse > self.previous_pulse + 0.07;
        self.previous_pulse = pulse;
        // Only strong onsets launch a wave. Sustained bass still drives the clouds.
        self.discharge = if beat && pulse >= 0.76 {
            1.0
        } else {
            (self.discharge - elapsed / 0.34).max(0.0)
        };
        for (band, energy) in target.into_iter().enumerate() {
            let difference = energy - self.levels[band];
            let time_constant = if difference > 0.0 { 0.035 } else { 0.22 };
            self.levels[band] += difference * (1.0 - (-elapsed / time_constant).exp());
            self.cooldown[band] -= elapsed;
            let strength = if band == 0 && beat {
                energy.max(pulse)
            } else {
                energy
            };
            if strength > 0.11 && (self.cooldown[band] <= 0.0 || (band == 0 && beat)) {
                self.cooldown[band] = [0.27, 0.19, 0.15][band];
                let count = 1 + (strength * 2.0).round() as usize;
                for _ in 0..count {
                    if self.impulses.len() < MAX_CLOUDS {
                        self.launch(band, strength);
                    }
                }
            }
        }
        // The surface responds to sustained energy more slowly than individual pulses.
        let energy = if active {
            (self.levels.iter().sum::<f32>() / 1.55).clamp(0., 1.)
        } else {
            0.
        };
        let response = if energy > self.reveal { 0.48 } else { 0.80 };
        self.reveal += (energy - self.reveal) * (1.0 - (-elapsed / response).exp());
        self.clouds.clear();
        self.clouds
            .extend(self.impulses.iter().map(|i| i.cloud(&self.neurons)));
    }

    fn launch(&mut self, band: usize, strength: f32) {
        let mut route = [0; ROUTE_LENGTH];
        let origin = random_index(&mut self.random, self.origins[band].len());
        route[0] = self.origins[band][origin];
        let mut length = 1;
        while length < route.len() {
            let neighbors = &self.neurons[route[length - 1]].neighbors;
            let offset = random_index(&mut self.random, neighbors.len());
            let next = neighbors[offset..]
                .iter()
                .chain(&neighbors[..offset])
                .find(|index| !route[..length].contains(index));
            let Some(&next) = next else { break };
            route[length] = next;
            length += 1;
        }
        if length > 1 {
            self.impulses.push(Impulse {
                route,
                length,
                band,
                strength,
                age: 0.0,
            });
        }
    }

    pub fn paint(&mut self, bounds: Bounds<Pixels>, window: &mut Window) {
        if let Some(renderer) = &mut self.metal
            && renderer.paint(
                bounds,
                window,
                [self.yaw, self.pitch],
                [self.phase, self.discharge, self.reveal],
                self.levels,
                &self.clouds,
            )
        {
            return;
        }
        self.paint_canvas(bounds, window);
    }

    fn paint_canvas(&self, bounds: Bounds<Pixels>, window: &mut Window) {
        let center = bounds.center();
        let scale = projection_scale(bounds, self.pitch);
        let (sin_yaw, cos_yaw) = self.yaw.sin_cos();
        let (sin_pitch, cos_pitch) = self.pitch.sin_cos();
        // Approximate the tissue and its activity with overlapping soft shadows.
        let glow = |window: &mut Window, p: Position, radius: f32, color: u32, opacity: f32| {
            let z = p.z * cos_yaw - p.x * sin_yaw;
            let depth = p.y * sin_pitch + z * cos_pitch;
            let perspective = scale * (7.5 / (7.5 - depth));
            let location = center
                + point(
                    perspective * (p.x * cos_yaw + p.z * sin_yaw),
                    perspective * (z * sin_pitch - p.y * cos_pitch - 0.04),
                );
            let r = perspective * radius;
            window.paint_drop_shadows(
                Bounds::from_corners(location - point(r, r), location + point(r, r)),
                r.into(),
                &[BoxShadow {
                    color: rgb(color).opacity(opacity * (0.65 + 0.2 * depth)).into(),
                    blur_radius: r * 0.85,
                    offset: Default::default(),
                    spread_radius: px(0.),
                    inset: false,
                }],
            );
        };
        for neuron in &self.neurons {
            glow(window, neuron.position, 0.092, 0x88baff, 0.14);
        }
        for cloud in &self.clouds {
            glow(
                window,
                cloud.center,
                cloud.radius * 0.75,
                BAND_COLORS[cloud.band as usize],
                cloud.intensity * 0.46,
            );
        }
    }
}

fn neurons(mesh: &Mesh) -> Vec<Neuron> {
    // Sample exposed tissue only, distributing paths over the whole surface.
    let surface: Vec<_> = mesh
        .vertices
        .iter()
        .filter(|v| v.occlusion < 0.55)
        .collect();
    (0..1800)
        .map(|i| Neuron::new(surface[i * surface.len() / 1800].position))
        .collect()
}

fn band_levels(spectrum: &[f32; BAR_COUNT]) -> [f32; 3] {
    // The logarithmic spectrum's boundaries at indices 8 and 22 are about 180 Hz and 2.5 kHz.
    [&spectrum[..8], &spectrum[8..22], &spectrum[22..]].map(|bins| {
        let peak = bins.iter().copied().fold(0.0, f32::max);
        let average = bins.iter().sum::<f32>() / bins.len() as f32;
        0.65 * peak + 0.35 * average
    })
}

fn random_index(state: &mut u32, length: usize) -> usize {
    *state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
    ((*state as u64 * length as u64) >> 32) as usize
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rotation_completes_a_full_turn_in_silence_and_pauses_while_dragging() {
        let mut brain = Brain::new();
        let silence = [0.0; BAR_COUNT];
        let frame = std::time::Duration::from_millis(16);

        let initial_yaw = brain.yaw;
        brain.previous_frame = Instant::now() - frame;
        brain.advance(&silence, Rhythm::default(), false, false);
        let phase = brain.phase;
        let yaw = brain.yaw;
        assert!(yaw > initial_yaw);
        assert!(brain.impulses.is_empty());

        brain.previous_frame = Instant::now() - frame;
        brain.advance(&silence, Rhythm::default(), false, true);
        assert_eq!(brain.yaw, yaw);
        assert!(brain.phase > phase);
        brain.rotate(point(px(20.0), px(0.0)));
        assert!(brain.yaw > yaw);

        brain.yaw = TAU - 0.001;
        brain.previous_frame = Instant::now() - frame;
        brain.advance(&silence, Rhythm::default(), false, false);
        assert!((0.0..0.02).contains(&brain.yaw));
    }

    #[test]
    fn separate_frequency_bands_send_impulses_along_connections_and_fade_in_silence() {
        let mut brain = Brain::new();
        for (band, bin) in [4, 17, 29].into_iter().enumerate() {
            let mut spectrum = [0.0; BAR_COUNT];
            spectrum[bin] = 0.85;
            brain.step(band_levels(&spectrum), Rhythm::default(), true, 0.016);
            assert!(!brain.impulses.is_empty());
            for impulse in &brain.impulses {
                assert_eq!(impulse.band, band);
                assert_eq!(brain.neurons[impulse.route[0]].band, band);
                for edge in impulse.route[..impulse.length].windows(2) {
                    assert!(brain.neurons[edge[0]].neighbors.contains(&edge[1]));
                }
            }

            for _ in 0..95 {
                brain.step([0.0; 3], Rhythm::default(), false, 0.016);
            }
            assert!(brain.impulses.is_empty());
            assert!(brain.levels[band] < 0.01);
        }
    }

    #[test]
    fn internal_links_join_existing_nodes_and_cross_both_hemispheres() {
        let brain = Brain::new();
        let links = connections(&brain.neurons);
        assert_eq!(std::mem::size_of::<Connection>(), 36);
        let nodes = links.iter().take_while(|l| l.kind == 2).collect::<Vec<_>>();
        let mut bands = [0; 3];
        for link in &links[nodes.len()..] {
            for point in [link.start, link.end] {
                assert!(nodes.iter().any(|n| n.start.distance_squared(point) == 0.0));
            }
            assert_eq!(link.start.x * link.end.x < 0.0, link.kind == 1);
            if link.kind == 1 {
                bands[link.band as usize] += 1;
            }
        }
        assert_eq!(bands, [4; 3]);
    }

    #[test]
    fn branches_fan_out_from_the_receiving_synapse() {
        let links = connections(&Brain::new().neurons);
        for (i, bridge) in links.iter().enumerate().filter(|(_, l)| l.kind == 1) {
            let target = if i % 2 == 1 { bridge.end } else { bridge.start };
            let children: Vec<_> = links
                .iter()
                .filter(|l| l.kind == 3 && l.parent as usize == i)
                .collect();
            assert_eq!(children.len(), 3);
            for child in children {
                assert_eq!(child.band, bridge.band);
                assert_eq!(child.start.distance_squared(target), 0.);
                assert!(child.end.distance_squared(target) > 0.);
            }
        }
    }

    #[test]
    fn sustained_energy_reveals_the_network_and_silence_restores_the_surface() {
        let mut brain = Brain::new();
        for _ in 0..120 {
            let previous = brain.reveal;
            brain.step([1.; 3], Rhythm::default(), true, 1. / 60.);
            assert!((previous..=previous + 0.035).contains(&brain.reveal));
        }
        assert!(brain.reveal > 0.95);
        for _ in 0..240 {
            let previous = brain.reveal;
            brain.step([0.; 3], Rhythm::default(), false, 1. / 60.);
            assert!((0.0..=previous).contains(&brain.reveal));
        }
        assert!(brain.reveal < 0.01);
    }

    #[test]
    fn discharge_requires_a_strong_onset_and_expires_even_with_sustained_bass() {
        let mut brain = Brain::new();
        let mut step = |pulse, active| {
            brain.step(
                [1., 0., 0.],
                Rhythm {
                    pulse,
                    ..Rhythm::default()
                },
                active,
                1. / 60.,
            );
            brain.discharge
        };
        assert_eq!(step(0.68, true), 0.);
        assert_eq!(step(0.98, true), 1.);
        for _ in 0..21 {
            step(0.98, true);
        }
        assert_eq!(step(0.98, true), 0.);
        assert_eq!(step(1., false), 0.);
        assert_eq!(step(0.89, true), 1.);
    }

    #[test]
    fn a_bass_attack_launches_impulses_during_the_band_cooldown() {
        let mut brain = Brain::new();
        brain.step([0.5, 0.0, 0.0], Rhythm::default(), true, 0.016);
        let count = brain.impulses.len();
        assert!(brain.cooldown[0] > 0.0);
        brain.step(
            [0.5, 0.0, 0.0],
            Rhythm {
                pulse: 0.9,
                ..Rhythm::default()
            },
            true,
            0.016,
        );
        assert!(brain.impulses.len() > count);
    }

    #[test]
    fn clouds_expand_and_fade_without_a_jump_at_route_boundaries() {
        let mut brain = Brain::new();
        brain.launch(0, 0.9);
        let impulse = &mut brain.impulses[0];
        let start = impulse.cloud(&brain.neurons);
        assert_eq!(start.intensity, 0.);
        impulse.age = 0.1;
        let active = impulse.cloud(&brain.neurons);
        assert!(active.intensity > 0.);
        assert!(active.radius > start.radius);
        for step in 1..impulse.length - 1 {
            impulse.age = (step as f32 - 0.001) / 5.;
            let before = impulse.cloud(&brain.neurons);
            impulse.age = (step as f32 + 0.001) / 5.;
            let after = impulse.cloud(&brain.neurons);
            assert!(before.center.distance_squared(after.center) < 0.0001);
        }
        impulse.age = (impulse.length - 1) as f32 / 5.;
        let end = impulse.cloud(&brain.neurons);
        assert!(end.intensity < 0.0001);
        assert!(end.radius > active.radius);
    }

    #[test]
    fn sustained_activity_stays_bounded_and_clears_in_silence() {
        let mut brain = Brain::new();
        for _ in 0..300 {
            brain.step([1.; 3], Rhythm::default(), true, 0.016);
            assert!(brain.clouds.len() <= MAX_CLOUDS);
        }
        for band in 0..3 {
            assert!(
                brain
                    .clouds
                    .iter()
                    .any(|c| c.band == band && c.intensity > 0.)
            );
        }
        for _ in 0..100 {
            brain.step([0.; 3], Rhythm::default(), false, 0.016);
        }
        assert!(brain.clouds.is_empty());
    }
}
