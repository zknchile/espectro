use crate::{rhythm::Rhythm, spectrum::BAR_COUNT};
use gpui::{Bounds, Path, Pixels, Point, Window, point, px, rgb};
use std::{f32::consts::TAU, time::Instant};

mod metal;
use metal::MetalBrain;

pub const BACKGROUND: u32 = 0x080b18;
pub const BAND_COLORS: [u32; 3] = [0xff9b63, 0x5de2ff, 0xb892ff];

fn projection_scale(bounds: Bounds<Pixels>) -> Pixels {
    (bounds.size.width * 0.275).min(bounds.size.height * 0.40)
}

const GOLDEN_ANGLE: f32 = 2.399_963_1;
const HEMISPHERE_NODES: usize = 780;
const DEPTHS: usize = 4;
const ROUTE_LENGTH: usize = 8;
const ROTATION_PERIOD: f32 = 24.0;

#[derive(Clone, Copy)]
struct Position {
    x: f32,
    y: f32,
    z: f32,
}

impl Position {
    fn distance_squared(self, other: Self) -> f32 {
        (self.x - other.x).powi(2) + (self.y - other.y).powi(2) + (self.z - other.z).powi(2)
    }
}

struct Neuron {
    position: Position,
    band: usize,
    surface: bool,
    neighbors: Vec<usize>,
}

impl Neuron {
    fn new(position: Position, surface: bool) -> Self {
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
            surface,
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
        self.age * [8.0, 12.0, 16.0][self.band]
    }
}

struct Projection {
    location: Point<Pixels>,
    depth: f32,
}

pub struct Brain {
    metal: Option<MetalBrain>,
    neurons: Vec<Neuron>,
    connections: Vec<(usize, usize)>,
    origins: [Vec<usize>; 3],
    impulses: Vec<Impulse>,
    levels: [f32; 3],
    cooldown: [f32; 3],
    previous_pulse: f32,
    random: u32,
    previous_frame: Instant,
    yaw: f32,
    pitch: f32,
}

impl Brain {
    pub fn new() -> Self {
        let mut brain = Self {
            metal: None,
            neurons: neurons(),
            connections: Vec::new(),
            origins: Default::default(),
            impulses: Vec::new(),
            levels: [0.0; 3],
            cooldown: [0.0; 3],
            previous_pulse: 0.0,
            random: 8101,
            previous_frame: Instant::now(),
            yaw: 0.92,
            pitch: 0.23,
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
        let mut brain = Self::new();
        brain.metal = MetalBrain::new(&brain.neurons, &brain.connections);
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

            // A few longer axons make the interior visible between the two surfaces.
            if a < HEMISPHERE_NODES && a % 4 == 0 && position.x.abs() < 0.26 {
                self.connect(a, a + HEMISPHERE_NODES);
            }
        }
    }

    fn connect(&mut self, a: usize, b: usize) {
        if !self.neurons[a].neighbors.contains(&b) {
            self.neurons[a].neighbors.push(b);
            self.neurons[b].neighbors.push(a);
            self.connections.push((a, b));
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
                let count = 2 + (strength * 10.0).round() as usize;
                for _ in 0..count {
                    self.launch(band, strength);
                }
            }
        }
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
                self.levels,
                &self.impulses,
            )
        {
            return;
        }
        self.paint_canvas(bounds, window);
    }

    fn paint_canvas(&self, bounds: Bounds<Pixels>, window: &mut Window) {
        let center = bounds.center();
        let scale = projection_scale(bounds);
        let (sin_yaw, cos_yaw) = self.yaw.sin_cos();
        let (sin_pitch, cos_pitch) = self.pitch.sin_cos();
        let projected: Vec<_> = self
            .neurons
            .iter()
            .map(|neuron| {
                let Position { x, y, z } = neuron.position;
                let rotated_z = z * cos_yaw - x * sin_yaw;
                let depth = y * sin_pitch + rotated_z * cos_pitch;
                let perspective = scale * (1.0 + 0.042 * self.levels[0]) * (4.8 / (4.8 - depth));
                Projection {
                    location: center
                        + point(
                            perspective * (x * cos_yaw + z * sin_yaw),
                            perspective * (rotated_z * sin_pitch - y * cos_pitch + 0.04),
                        ),
                    depth,
                }
            })
            .collect();

        let mut axons: [[Path<Pixels>; 3]; DEPTHS] = std::array::from_fn(|_| batches(center));
        let mut cells: [[Path<Pixels>; 3]; DEPTHS] = std::array::from_fn(|_| batches(center));
        for &(a, b) in &self.connections {
            let (p, q) = (&projected[a], &projected[b]);
            let layer = depth_layer((p.depth + q.depth) * 0.5);
            let band = self.neurons[a].band;
            line(
                &mut axons[layer][band],
                p.location,
                q.location,
                0.32 + 0.14 * layer as f32,
            );
        }
        for (neuron, p) in self.neurons.iter().zip(&projected) {
            let layer = depth_layer(p.depth);
            let radius = if neuron.surface { 0.54 } else { 0.40 };
            diamond(
                &mut cells[layer][neuron.band],
                p.location,
                radius + 0.17 * layer as f32,
            );
        }
        for (layer, (axons, cells)) in axons.into_iter().zip(cells).enumerate() {
            for (band, (axons, cells)) in axons.into_iter().zip(cells).enumerate() {
                let color = rgb(BAND_COLORS[band]);
                let depth = layer as f32;
                let energy = self.levels[band];
                paint_batch(
                    window,
                    axons,
                    color.opacity(0.07 + 0.085 * depth + 0.18 * energy),
                );
                paint_batch(
                    window,
                    cells,
                    color.opacity(0.26 + 0.14 * depth + 0.22 * energy),
                );
            }
        }

        let mut halos = batches(center);
        let mut trails = batches(center);
        let mut cores = batches(center);
        for impulse in &self.impulses {
            let progress = impulse.progress();
            let step = progress as usize;
            let blend = progress.fract();
            let p = projected[impulse.route[step]].location;
            let q = projected[impulse.route[step + 1]].location;
            let head = p + (q - p) * blend;
            let tail = if step == 0 {
                p
            } else {
                let previous = projected[impulse.route[step - 1]].location;
                previous + (p - previous) * blend
            };
            let band = impulse.band;
            line(&mut halos[band], p, head, 3.6);
            line(&mut trails[band], tail, p, 0.75);
            line(&mut trails[band], p, head, 1.15);
            diamond(&mut halos[band], head, 4.0 + 2.0 * impulse.strength);
            diamond(&mut trails[band], head, 1.9 + impulse.strength);
            diamond(&mut cores[band], head, 0.85 + 0.95 * impulse.strength);
        }
        for (band, ((halo, trail), core)) in halos.into_iter().zip(trails).zip(cores).enumerate() {
            let color = rgb(BAND_COLORS[band]);
            paint_batch(window, halo, color.opacity(0.15));
            paint_batch(window, trail, color.opacity(0.84));
            paint_batch(window, core, rgb(0xf2faff));
        }
    }
}

fn neurons() -> Vec<Neuron> {
    let mut neurons = Vec::new();
    for side in [-1.0_f32, 1.0] {
        for index in 0..HEMISPHERE_NODES {
            let (ring, vertical, length) = sphere(index, HEMISPHERE_NODES);
            let fold = (16.0 * length + 2.8 * (7.0 * vertical + 3.0 * ring).sin()).sin()
                * (8.0 * vertical - 2.0 * ring).cos();
            let surface = index % 6 != 0;
            let shell = if surface {
                1.0 + 0.10 * fold
            } else {
                0.62 + 0.20 * fold
            };
            // Flatten the inner surface to leave the fissure between the hemispheres.
            let width = if ring < 0.0 { 0.43 } else { 0.63 };
            neurons.push(Neuron::new(
                Position {
                    x: side * (0.50 + width * ring * shell),
                    y: 0.20 + 0.83 * vertical * shell + 0.065 * length,
                    z: 1.49 * length * shell + 0.09 * vertical,
                },
                surface,
            ));
        }
    }

    for side in [-1.0_f32, 1.0] {
        for index in 0..102 {
            let (ring, vertical, length) = sphere(index, 102);
            let fold = 1.0 + 0.10 * (vertical * 43.0).cos();
            neurons.push(Neuron::new(
                Position {
                    x: side * 0.33 + 0.35 * ring * fold,
                    y: -0.53 + 0.29 * vertical,
                    z: -0.90 + 0.50 * length * fold,
                },
                true,
            ));
        }
    }
    for index in 0..64 {
        let (sin, cos) = (index as f32 * GOLDEN_ANGLE).sin_cos();
        let along = index as f32 / 63.0;
        let radius = 0.17 - 0.065 * along;
        neurons.push(Neuron::new(
            Position {
                x: radius * cos,
                y: -0.47 - along * 0.59,
                z: -0.37 - along * 0.25 + radius * sin,
            },
            true,
        ));
    }
    neurons
}

fn sphere(index: usize, count: usize) -> (f32, f32, f32) {
    let vertical = 1.0 - 2.0 * (index as f32 + 0.5) / count as f32;
    let radius = (1.0 - vertical * vertical).sqrt();
    let (sin, cos) = (index as f32 * GOLDEN_ANGLE).sin_cos();
    (radius * cos, vertical, radius * sin)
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

fn depth_layer(depth: f32) -> usize {
    (((depth + 1.5) * (DEPTHS as f32 / 3.0)) as usize).min(DEPTHS - 1)
}

fn batches(center: Point<Pixels>) -> [Path<Pixels>; 3] {
    std::array::from_fn(|_| Path::new(center))
}

fn paint_batch(window: &mut Window, path: Path<Pixels>, color: gpui::Rgba) {
    if !path.vertices.is_empty() {
        window.paint_path(path, color);
    }
}

fn triangle(path: &mut Path<Pixels>, a: Point<Pixels>, b: Point<Pixels>, c: Point<Pixels>) {
    // GPUI's path shader interprets (0, 1) as a filled vertex.
    let solid = point(0.0, 1.0);
    path.push_triangle((a, b, c), (solid, solid, solid));
}

fn line(path: &mut Path<Pixels>, from: Point<Pixels>, to: Point<Pixels>, width: f32) {
    let dx = f32::from(to.x - from.x);
    let dy = f32::from(to.y - from.y);
    let length = dx.hypot(dy);
    if length < 0.01 {
        return;
    }
    let offset = point(px(-dy), px(dx)) * (width * 0.5 / length);
    triangle(path, from - offset, to - offset, to + offset);
    triangle(path, from - offset, to + offset, from + offset);
}

fn diamond(path: &mut Path<Pixels>, center: Point<Pixels>, radius: f32) {
    let x = point(px(radius), px(0.0));
    let y = point(px(0.0), px(radius));
    triangle(path, center - y, center + x, center + y);
    triangle(path, center - y, center + y, center - x);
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
        let yaw = brain.yaw;
        assert!(yaw > initial_yaw);
        assert!(brain.impulses.is_empty());

        brain.previous_frame = Instant::now() - frame;
        brain.advance(&silence, Rhythm::default(), false, true);
        assert_eq!(brain.yaw, yaw);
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

            for _ in 0..65 {
                brain.step([0.0; 3], Rhythm::default(), false, 0.016);
            }
            assert!(brain.impulses.is_empty());
            assert!(brain.levels[band] < 0.01);
        }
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
}
