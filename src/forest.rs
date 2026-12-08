use crate::rhythm::Rhythm;
use gpui::{Bounds, Pixels, Window, fill, point, px, rgb, size};
use std::time::Instant;

mod metal;
use metal::{Artwork, Renderer};

const HEIGHT: i32 = 144;
const GROUND: i32 = 103;
const IDLE_SPEED: f32 = 17.0;
const TILE_VARIANTS: i32 = 128;
const BASE_JUMP_HEIGHT: i32 = 15;
const BEAT_JUMP_HEIGHT: i32 = 10;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Wing {
    Folded,
    Up,
    Out,
    Down,
}

pub struct Forest {
    renderer: Renderer,
    travel: f64,
    speed: f32,
    last_attack: Option<Instant>,
    jump_remaining: f32,
    jump_duration: f32,
    jump_height: f32,
}

impl Default for Forest {
    fn default() -> Self {
        Self {
            renderer: Renderer::default(),
            travel: 0.0,
            speed: IDLE_SPEED,
            last_attack: None,
            jump_remaining: 0.0,
            jump_duration: 0.0,
            jump_height: 0.0,
        }
    }
}

impl Forest {
    pub fn advance(
        &mut self,
        elapsed: f32,
        rhythm: Rhythm,
        audio_active: bool,
        last_attack: Option<Instant>,
    ) {
        let target = if audio_active {
            rhythm
                .beat_interval
                .map_or(36.0, |interval| (19.0 / interval).clamp(22.0, 76.0))
        } else {
            IDLE_SPEED
        };
        self.speed += (target - self.speed) * (1.0 - (-elapsed / 0.3).exp());
        self.travel += f64::from(self.speed * elapsed);

        self.jump_remaining = (self.jump_remaining - elapsed).max(0.0);
        if audio_active
            && last_attack.is_some()
            && last_attack != self.last_attack
            && self.jump_remaining == 0.0
        {
            self.jump_duration = rhythm
                .beat_interval
                .map_or(0.37, |interval| (interval * 0.8).clamp(0.19, 0.43));
            self.jump_remaining = self.jump_duration;
            self.jump_height = BASE_JUMP_HEIGHT as f32 + rhythm.pulse * BEAT_JUMP_HEIGHT as f32;
        }
        self.last_attack = last_attack;
    }

    pub fn paint(&mut self, bounds: Bounds<Pixels>, window: &mut Window) {
        if bounds.size.width <= px(0.0) || bounds.size.height <= px(0.0) {
            return;
        }
        let scale = f32::from(bounds.size.height) / HEIGHT as f32;
        let width = (f32::from(bounds.size.width) / scale).ceil() as i32;
        let stride = (self.travel / 5.0) as usize % 4;
        let jump = self.jump_pose();
        if self
            .renderer
            .paint(bounds, window, width, scale, self.travel, jump)
        {
            return;
        }
        let mut scene = PixelScene {
            width,
            scroll_fraction: 0.0,
            target: Target::Canvas {
                bounds,
                scale,
                window,
            },
        };
        scene.paint(self.travel, |scene| {
            scene.duck_shadow(jump.map_or(0, |(lift, _)| lift));
            scene.duck(stride, jump);
        });
    }

    fn jump_pose(&self) -> Option<(i32, Wing)> {
        if self.jump_remaining == 0.0 {
            return None;
        }
        let phase = 1.0 - self.jump_remaining / self.jump_duration;
        let lift = (4.0 * phase * (1.0 - phase) * self.jump_height).round() as i32;
        // Hold the widest pose around the top of the jump.
        let wing = match phase {
            ..0.24 => Wing::Up,
            ..0.68 => Wing::Out,
            ..0.92 => Wing::Down,
            _ => Wing::Folded,
        };
        Some((lift, wing))
    }
}

struct PixelScene<'a> {
    width: i32,
    scroll_fraction: f32,
    target: Target<'a>,
}

enum Target<'a> {
    Canvas {
        bounds: Bounds<Pixels>,
        scale: f32,
        window: &'a mut Window,
    },
    Record(&'a mut Artwork),
}

#[derive(Clone, Copy)]
struct Scroll {
    speed: f64,
    spacing: i32,
    origin: f64,
}

impl Scroll {
    const fn new(speed: f64, spacing: i32) -> Self {
        Self {
            speed,
            spacing,
            origin: 0.0,
        }
    }

    fn visible(self, travel: f64, width: i32) -> (f32, impl Iterator<Item = (usize, i32)>) {
        let spacing = self.spacing;
        let scroll =
            ((travel + self.origin) * self.speed).rem_euclid(f64::from(spacing * TILE_VARIANTS));
        let offset = scroll as i32;
        let fraction = (scroll.fract() * 2.0).floor() as f32 * 0.5;
        let first = offset / spacing - 1;
        let last = (offset + width) / spacing + 1;
        let tiles = (first..=last).map(move |tile| {
            (
                tile.rem_euclid(TILE_VARIANTS) as usize,
                tile * spacing - offset,
            )
        });
        (fraction, tiles)
    }
}

impl PixelScene<'_> {
    fn paint(&mut self, travel: f64, duck: impl FnOnce(&mut PixelScene<'_>)) {
        self.sky_and_hills(travel);
        self.far_pines(travel);
        self.woodland(travel);
        self.path(travel);
        duck(self);
        self.foreground(travel);
    }

    fn rect(&mut self, x: i32, y: i32, w: i32, h: i32, color: u32) {
        self.detail(x as f32, y as f32, w as f32, h as f32, color);
    }

    fn fill_width(&mut self, y: i32, h: i32, color: u32) {
        if let Target::Record(artwork) = &mut self.target {
            artwork.push_full_width(y, h, color);
        } else {
            self.rect(0, y, self.width, h, color);
        }
    }

    // Detail coordinates use half units, with edges snapped to display pixels.
    fn detail(&mut self, x: f32, y: f32, w: f32, h: f32, color: u32) {
        let (bounds, scale, window) = match &mut self.target {
            Target::Canvas {
                bounds,
                scale,
                window,
            } => (bounds, scale, window),
            Target::Record(artwork) => {
                artwork.push(x, y, w, h, color);
                return;
            }
        };
        let device = window.scale_factor();
        let align = |point: f32| px((point * device).round() / device);
        let ox = f32::from(bounds.origin.x);
        let oy = f32::from(bounds.origin.y);
        let x = x - self.scroll_fraction;
        let left = align(ox + x * *scale);
        let right = align(ox + (x + w) * *scale);
        let top = align(oy + y * *scale);
        let bottom = align(oy + (y + h) * *scale);
        if left == right || top == bottom {
            return;
        }
        window.paint_quad(fill(
            Bounds::new(point(left, top), size(right - left, bottom - top)),
            rgb(color),
        ));
    }

    fn tiles(
        &mut self,
        travel: f64,
        scroll: Scroll,
        mut paint: impl FnMut(&mut PixelScene<'_>, i32, u32),
    ) {
        if let Target::Record(artwork) = &mut self.target {
            let width = self.width;
            artwork.tiles(scroll, |artwork, seed| {
                let mut tile = PixelScene {
                    width,
                    scroll_fraction: 0.0,
                    target: Target::Record(artwork),
                };
                paint(&mut tile, 0, hash(seed));
            });
            return;
        }
        let (fraction, tiles) = scroll.visible(travel, self.width);
        self.scroll_fraction = fraction;
        for (seed, offset) in tiles {
            paint(self, offset, hash(seed as u32));
        }
        self.scroll_fraction = 0.0;
    }

    fn disk(&mut self, x: i32, y: i32, radius: i32, color: u32) {
        let diameter = radius * 2;
        for row in -diameter..diameter {
            let dy = row as f32 * 0.5 + 0.25;
            let half = (((radius * radius) as f32 - dy * dy).sqrt() * 2.0).round() * 0.5;
            self.detail(
                x as f32 - half,
                y as f32 + row as f32 * 0.5,
                half * 2.0,
                0.5,
                color,
            );
        }
    }

    fn sky_and_hills(&mut self, travel: f64) {
        let sky = [
            (0, 0x111f3a),
            (24, 0x273d61),
            (44, 0x57577b),
            (66, 0xa56981),
            (88, 0xe89486),
            (106, 0xf7ba95),
        ];
        for pair in sky.windows(2) {
            let (start, from) = pair[0];
            let (end, to) = pair[1];
            for y in start..end {
                let t = (y - start) as f32 / (end - start) as f32;
                self.fill_width(y, 1, blend(from, to, t));
            }
        }
        if let Target::Record(artwork) = &mut self.target {
            artwork.sun();
        } else {
            self.sun(self.width * 5 / 8);
        }
        self.tiles(travel, Scroll::new(0.11, 59), |scene, x, seed| {
            let y = 29 + (seed % 28) as i32;
            let mist = blend(0x685d7e, 0xd68f91, (y - 29) as f32 / 28.0);
            scene.rect(x, y, 28, 2, mist);
            scene.rect(x + 10, y - 1, 28, 1, mist);
            scene.detail(
                x as f32 + 4.5,
                y as f32 + 1.5,
                25.0,
                0.5,
                blend(mist, 0xffbf9a, 0.45),
            );

            let peak = 60 + (seed / 29 % 14) as i32;
            for step in 0..20 {
                let step = step as f32;
                let y = peak as f32 + step * 1.5;
                let ridge = (x + 31) as f32 - step * 0.5;
                let left = ridge - 3.0 - step * 2.0;
                let right = ridge + 4.0 + step * 3.0;
                let slope = blend(0x87647e, 0x534e70, step / 19.0);
                let shadow = blend(0x674f73, 0x41435f, step / 19.0);
                scene.detail(left, y, ridge - left, 1.5, slope);
                scene.detail(ridge, y, right - ridge, 1.5, shadow);
            }
        });
        self.fill_width(94, 10, 0x453f5c);
    }

    fn sun(&mut self, x: i32) {
        self.disk(x, 51, 24, 0xd58a87);
        self.disk(x, 51, 22, 0xffb88f);
        self.disk(x, 49, 20, 0xffd5a4);
        self.disk(x + 1, 46, 17, 0xffe4b9);
    }

    fn far_pines(&mut self, travel: f64) {
        self.tiles(travel, Scroll::new(0.29, 13), |scene, x, seed| {
            let height = 17 + (seed % 23) as i32;
            let color = [0x4c5368, 0x405365, 0x394d61][(seed / 23 % 3) as usize];
            let base = 101 + (seed / 69 % 5) as i32;
            scene.rect(x - 1, base - height, 3, height, color);
            for branch in 0..5 {
                let half = branch + 1;
                let y = base - height + 2 + branch * (height - 5) / 6;
                let light = blend(color, 0xbf9ba6, 0.21);
                scene.rect(x - half, y, half * 2 + 1, 5, color);
                scene.rect(x - half - 1, y + 4, half * 2 + 3, 2, color);
                scene.detail((x - half) as f32, y as f32, half as f32, 0.5, light);
            }
        });
        self.fill_width(101, 7, 0x394d61);
    }

    fn woodland(&mut self, travel: f64) {
        self.tiles(travel, Scroll::new(0.58, 40), |scene, x, seed| {
            let x = x + (seed % 9) as i32;
            let top = 27 + (seed / 9 % 31) as i32;
            scene.rect(x - 2, top + 9, 5, 105 - top, 0x263f48);
            scene.rect(x - 1, top + 15, 1, 87 - top, 0x42606a);
            scene.rect(x - 8, top + 19, 7, 3, 0x263f48);
            scene.rect(x - 10, top + 16, 3, 5, 0x263f48);
            scene.crown(x - 1, top, 0x2e5360, 0x47717a);
            scene.crown(x - 10, top + 9, 0x294c56, 0x3d6570);
            if seed & 1 == 0 {
                scene.crown(x + 9, top + 5, 0x315662, 0x527983);
            }
        });

        self.tiles(travel, Scroll::new(0.67, 14), |scene, x, seed| {
            let height = 4 + (seed % 8) as i32;
            let y = 105 - height;
            scene.rect(x + 1, y + 2, 14, height, 0x24464b);
            scene.rect(x + 4, y, 7, 2, 0x386065);
            scene.rect(x - 2, y + 4, 6, height - 2, 0x24464b);
        });
    }

    fn crown(&mut self, x: i32, y: i32, shade: u32, lit: u32) {
        self.rect(x - 7, y, 15, 2, lit);
        self.rect(x - 12, y + 2, 25, 4, shade);
        self.rect(x - 15, y + 6, 31, 5, shade);
        self.rect(x - 10, y + 11, 23, 3, shade);
        self.rect(x - 5, y + 14, 14, 2, shade);
        self.rect(x - 9, y + 3, 12, 2, lit);
        self.rect(x - 12, y + 6, 5, 2, lit);
        self.rect(x + 3, y + 8, 7, 2, lit);
        let rim = blend(lit, 0xced1a5, 0.43);
        let midtone = blend(shade, lit, 0.52);
        let x = x as f32;
        let y = y as f32;
        for (dx, dy, w, color) in [
            (-5.5, 0.0, 9.0, rim),
            (-10.5, 3.0, 8.0, rim),
            (-13.5, 6.0, 5.0, rim),
            (4.5, 4.5, 5.0, midtone),
            (-6.0, 7.0, 7.5, midtone),
            (6.5, 8.0, 5.0, rim),
            (-11.5, 10.0, 6.5, midtone),
            (-0.5, 11.5, 5.0, midtone),
            (3.0, 13.5, 4.0, midtone),
        ] {
            self.detail(x + dx, y + dy, w, 0.5, color);
        }
    }

    fn path(&mut self, travel: f64) {
        for (y, height, color) in [
            (GROUND, 2, 0x73916b),
            (GROUND + 2, 7, 0x4f6655),
            (GROUND + 9, 12, 0x384c49),
            (GROUND + 21, 20, 0x263b40),
        ] {
            self.fill_width(y, height, color);
        }
        self.tiles(travel, Scroll::new(1.0, 16), |scene, x, seed| {
            let x = x + (seed % 7) as i32;
            let y = GROUND + 3 + (seed / 17 % 31) as i32;
            scene.rect(x, y, 6, 2, 0x1e3438);
            scene.rect(x + 2, y - 1, 5, 1, 0x536658);
            scene.rect(x + 8, GROUND + 2, 4, 2, 0x90a37b);
            scene.rect(x + 11, GROUND, 2, 1, 0xb2b785);
            let grass_x = (x + 10) as f32;
            let surface = GROUND as f32;
            scene.detail(grass_x, surface - 1.5, 0.5, 2.5, 0x78996d);
            scene.detail(grass_x + 0.5, surface - 0.5, 1.0, 0.5, 0xb8bb87);
            scene.detail(x as f32 + 1.5, y as f32 - 1.0, 3.0, 0.5, 0x708372);
            if seed % 4 == 0 {
                scene.rect(x + 2, GROUND - 3, 1, 3, 0x648568);
                scene.rect(x, GROUND - 4, 2, 1, 0xd1ab84);
                scene.detail(x as f32 + 0.5, surface - 4.5, 1.0, 0.5, 0xf1c88e);
            }
        });
    }

    fn duck_shadow(&mut self, lift: i32) {
        let shadow = 26 - lift / 3;
        self.rect(self.width / 2 - shadow / 2, GROUND + 1, shadow, 2, 0x384c40);
    }

    fn duck(&mut self, stride: usize, jump: Option<(i32, Wing)>) {
        let x = self.width / 2;
        let lift = jump.map_or(0, |(lift, _)| lift);
        let bob = if jump.is_none() {
            [0, -1, 0, -1][stride]
        } else {
            0
        };
        let y = GROUND - 25 - lift + bob;

        let (back, front) = if jump.is_some() {
            ((-7, -10, GROUND - lift - 3), (0, 3, GROUND - lift - 2))
        } else {
            [
                ((-6, -10, GROUND), (0, 3, GROUND)),
                ((-6, -5, GROUND - 2), (0, 1, GROUND)),
                ((-5, 2, GROUND), (0, -6, GROUND)),
                ((-6, -7, GROUND), (0, 2, GROUND - 2)),
            ][stride]
        };
        let outline = 0x382835;
        for ((leg, foot, floor), color) in [(back, 0xbf6548), (front, 0xffad56)] {
            let shin = x + leg;
            let toe = x + foot;
            let left = shin.min(toe);
            self.rect(shin, y + 18, 4, floor - (y + 18), outline);
            self.rect(shin + 1, y + 19, 2, floor - (y + 20), color);
            self.rect(left, floor - 3, (shin - toe).abs() + 3, 2, color);
            self.rect(toe, floor - 2, 7, 2, outline);
            self.rect(toe + 1, floor - 2, 5, 1, color);
        }

        const DUCK: [&[u8; 32]; 21] = [
            b"..................######........",
            b"................##WWWWWW##......",
            b"...............#WWLLLLWWWW#.....",
            b"..............#WWLLWWWWWWWW#....",
            b"..............#WLWWWWEWWWWW#....",
            b".............#WWWWWWWEEWWWW#....",
            b".............#WWWWWWWEEWWW######",
            b".............#WWWWWWWWPP#OOAAOO#",
            b".............#WWWWWWWWPP#AAAAAA#",
            b".............#WWWWWWWWPP#DDDDD#.",
            b"##...........#SWWWWWWWWW###DDD#.",
            b"#W##.........#SSWWWWWWWWW#####..",
            b"#WWW###....##SSSWWWWWWWWW#......",
            b".#WWWWW####WWWWWWWWWWWWWW#......",
            b"..#SWWWWWWWWWWWWWWWWWWWWW#......",
            b"...#SWWWWWWWWWWWWWWWWWWW#.......",
            b"....#SWWWWWWWWWWWWWWWWWW#.......",
            b"....#SSWWWWWWWWWWWWWWW##........",
            b".....#SSWWWWWWWWWWWS##..........",
            b"......##SSSSSSSSSS##............",
            b"........##########..............",
        ];
        let left = x - 16;
        for (row, pixels) in DUCK.iter().enumerate() {
            for (column, &pixel) in pixels.iter().enumerate() {
                let color = match pixel {
                    b'#' => outline,
                    b'L' => 0xfff5d7,
                    b'W' => 0xf4ddad,
                    b'S' => 0xbaaba8,
                    b'P' => 0xf6ba96,
                    b'O' => 0xffcf75,
                    b'A' => 0xffab53,
                    b'D' => 0xc96542,
                    b'E' => 0x322637,
                    _ => continue,
                };
                self.rect(left + column as i32, y + row as i32, 1, 1, color);
            }
        }

        for (dx, dy, w, h, color) in [
            (18.5, 2.0, 4.0, 0.5, 0xfffae5),
            (16.5, 3.0, 0.5, 2.0, 0xfffae5),
            (21.0, 4.5, 0.5, 1.0, 0xfffae5),
            (26.5, 7.5, 1.0, 0.5, 0x9a5543),
            (28.0, 8.0, 2.0, 0.5, 0xffd486),
            (25.0, 9.5, 5.0, 0.5, 0xa65242),
        ] {
            self.detail(left as f32 + dx, y as f32 + dy, w, h, color);
        }

        let wing = jump.map_or(Wing::Folded, |(_, wing)| wing);
        self.duck_wing(left, y, wing);
    }

    fn duck_wing(&mut self, left: i32, top: i32, wing: Wing) {
        let (x, y, sprite): (i32, i32, &[&[u8]]) = match wing {
            Wing::Up => (
                -6,
                -5,
                &[
                    b"##",
                    b"#L#...##",
                    b"#LL#..#L#",
                    b"#LLL#.#LL#",
                    b".#LLL##LLL#..##",
                    b".#LLLL#LLLL#.#L#",
                    b"..#LLLWLWWW#.#LL#",
                    b"..#SLWWWWWWW##LLL#",
                    b"...#SLLWWWWWWWWLW#",
                    b"....#SLLWWWWWWWWW#",
                    b".....#SLLWWWWWWWWW#",
                    b"......#SSLLWWWWWWWW#",
                    b".......#SSSLLWWWWWWW#",
                    b"........#SSSSLLWWWWWW#",
                    b".........#SSSSSWWWWWW#",
                    b"..........#SSSSSWWWWWW#",
                    b"...........#SSSSSWWWWW#",
                    b"............#SSSSWWWW#",
                    b".............#SSSWWW#",
                    b"...............#####",
                ],
            ),
            Wing::Out => (
                -13,
                6,
                &[
                    b".#######",
                    b"#LLLLLLL######",
                    b".#LLLLLLLLLLLL#####",
                    b"..###SLLLLLLLLLLLLW####",
                    b"###LLLWWWWWWWWWWWWWWWLL###",
                    b"#LLLLLLWWWWWWWWWWWWWWWWWWL##",
                    b".###SSLLLWWWWWWWWWWWWWWWWWWW#",
                    b"..###LLLSSSWWWWWWWWWWWWWWWWWW#",
                    b"..#LLLWWSWWWWWWWWWWWWWWWWWWWW#",
                    b"...####SSSSSSWWWWWWWWWWWWWW##",
                    b".......#SSSSSSSSWWWWWWWWW##",
                    b"........####SSSSSSWWWW###",
                    b"............##########",
                ],
            ),
            Wing::Down => (
                -7,
                11,
                &[
                    b"..............########",
                    b"...........###LLLLLLLW##",
                    b".........##LLLLLWWWWWWWW#",
                    b".......##LLLLWWWWWWWWWWW#",
                    b".....##LLLLWWWWWWWWWWWW#",
                    b"....#LLLLWWWWWWWWWWWWW#",
                    b"...#LLLWWWWWWWWWWWWWS#",
                    b"..#LLWWWWWWWWWWWWWSS#",
                    b".#LLWWWWWWWWWWWWSS##",
                    b"#LLWWWWWWWWWWSSS##",
                    b"#LWWWWWWWWSSS####",
                    b"#WWWSS#####SS#",
                    b"#SS###...####",
                    b"###",
                ],
            ),
            Wing::Folded => (
                7,
                14,
                &[
                    b"...LLLLLL",
                    b".LLLWWWWWWS",
                    b"LWWWWWWWWSS",
                    b".SSWWWWSSS",
                    b"...SSSSS",
                ],
            ),
        };
        for (row, pixels) in sprite.iter().enumerate() {
            for (column, pixel) in pixels.iter().enumerate() {
                let color = match pixel {
                    b'#' => 0x624754,
                    b'L' => 0xfff9df,
                    b'W' => 0xf0cf9e,
                    b'S' => 0xbe9e97,
                    _ => continue,
                };
                self.rect(left + x + column as i32, top + y + row as i32, 1, 1, color);
            }
        }
    }

    fn foreground(&mut self, travel: f64) {
        self.tiles(
            travel,
            Scroll {
                origin: 42.0,
                ..Scroll::new(1.53, 105)
            },
            |scene, x, seed| {
                let tree_x = x + (seed % 19) as i32;
                let trunk = 6 + (seed >> 5) as i32 % 9;
                let height = 63 + (seed >> 10) as i32 % 64;
                let base = 116 + (seed >> 17) as i32 % 6;
                scene.foreground_tree(tree_x, base, trunk, height);

                let bush_x = x + 52 + (seed >> 20) as i32 % 18;
                let bush_width = 20 + (seed >> 24) as i32 % 17;
                let bush_height = 9 + (seed >> 27) as i32 % 13;
                scene.foreground_bush(bush_x, base + 3, bush_width, bush_height);
            },
        );

        self.tiles(travel, Scroll::new(1.6, 27), |scene, x, seed| {
            let y = 126 + (seed % 12) as i32;
            scene.rect(x - 7, y + 6, 24, HEIGHT - y - 6, 0x14282e);
            scene.rect(x - 1, y + 2, 13, 6, 0x1a333a);
            scene.rect(x + 3, y, 5, 2, 0x36544f);
            scene.rect(x + 13, y + 4, 2, 6, 0x36544f);
        });
    }

    fn foreground_tree(&mut self, x: i32, base: i32, trunk: i32, height: i32) {
        let shade = 0x14282e;
        let top = base - height;
        let crown = trunk + height / 8;
        let branch = top + height / 3;
        let left = x - trunk / 2;
        self.rect(left, top + 6, trunk, height - 6, shade);
        self.rect(left + 1, branch + 4, 2, base - branch - 11, 0x29404a);
        self.rect(x + 1, branch + 12, trunk / 4, base - branch - 19, 0x1d343c);
        self.rect(left - 3, base - 19, 4, 15, shade);
        self.rect(left - 6, base - 9, trunk + 12, 9, shade);
        self.rect(left - 10, base - 4, trunk + 21, 4, shade);
        self.rect(x, branch, crown, 4, shade);
        self.rect(x + crown - 4, top + 9, 5, branch - top - 5, shade);

        self.rect(x - crown / 2, top, crown + 7, 4, 0x25424a);
        self.rect(x - crown, top + 4, crown * 2 + 5, 7, shade);
        self.rect(x - crown - 4, top + 11, crown * 2 + 12, 6, shade);
        self.rect(x - crown + 2, top + 17, crown * 2, 5, shade);
        self.rect(x + crown / 3, top + 18, crown + 4, 7, shade);
        self.rect(x - crown + 1, top + 6, crown / 2 + 2, 2, 0x25424a);
        self.rect(x - 6, top + 12, crown / 2 + 4, 2, 0x294750);
        self.rect(x + crown / 2, top + 19, crown / 2, 2, 0x25424a);

        let x = x as f32;
        let y = top as f32;
        let spread = crown as f32;
        for (dx, dy, w, color) in [
            (-0.5, 0.0, 0.55, 0x52736b),
            (-0.78, 4.0, 0.33, 0x416760),
            (0.23, 4.5, 0.44, 0x345851),
            (-0.91, 8.0, 0.35, 0x2b514f),
            (-0.24, 10.5, 0.50, 0x426961),
            (0.45, 16.0, 0.30, 0x345851),
            (0.30, 19.0, 0.42, 0x426961),
        ] {
            let snap = |value: f32| (value * 2.0).round() * 0.5;
            let leaf_x = x + snap(spread * dx);
            self.detail(leaf_x, y + dy, snap(spread * w), 0.5, color);
            self.detail(leaf_x + 1.5, y + dy + 0.5, 2.0, 0.5, color);
        }
        let bark_x = left as f32 + 1.0;
        let bark = (base - branch) as f32;
        self.detail(bark_x, branch as f32 + 5.5, 0.5, bark - 24.0, 0x46615b);
        self.detail(bark_x + 2.5, base as f32 - 18.5, 0.5, 13.0, 0x344e48);
        self.detail(bark_x - 3.0, base as f32 - 5.5, 4.0, 0.5, 0x344e48);
    }

    fn foreground_bush(&mut self, x: i32, base: i32, width: i32, height: i32) {
        let left = x - width / 2;
        let top = base - height;
        let shoulder = height / 3;
        self.rect(
            left,
            top + shoulder * 2,
            width,
            height - shoulder * 2,
            0x1a3438,
        );
        self.rect(left + 3, top + shoulder, width - 6, shoulder * 2, 0x1d3f42);
        self.rect(left + width / 3, top, width / 3 + 2, height - 2, 0x254b4b);
        self.rect(left + 4, top + shoulder, width / 4, 2, 0x38625c);
        self.rect(left + width / 3 + 2, top + 1, width / 4, 2, 0x49716a);
        self.rect(left + width - 10, top + shoulder + 2, 6, 2, 0x38625c);
        self.rect(left + 2, base - 3, width - 4, 3, 0x14282e);
        self.detail(
            (left + width / 3 + 3) as f32,
            top as f32 + 1.0,
            (width / 5) as f32,
            0.5,
            0x759482,
        );
        for (dx, dy) in [
            (width / 4, shoulder + 2),
            (width / 2, shoulder + 3),
            (width * 3 / 4, shoulder + 4),
        ] {
            let x = (left + dx) as f32;
            let y = (top + dy) as f32;
            self.detail(x, y, 2.5, 0.5, 0x618375);
            self.detail(x + 0.5, y + 0.5, 0.5, 0.5, 0x618375);
        }
    }
}

fn hash(seed: u32) -> u32 {
    let mixed = (seed ^ 0x9e37_79b9).wrapping_mul(0x85eb_ca6b);
    (mixed ^ (mixed >> 16)).wrapping_mul(0xc2b2_ae35)
}

fn blend(from: u32, to: u32, t: f32) -> u32 {
    let channel = |shift: u32| {
        let start = ((from >> shift) & 255) as f32;
        let end = ((to >> shift) & 255) as f32;
        ((start + (end - start) * t).round() as u32) << shift
    };
    channel(16) | channel(8) | channel(0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Duration;

    #[test]
    fn faster_beats_scroll_faster_and_silence_keeps_moving() {
        let distance = |beat_interval, active| {
            let mut forest = Forest::default();
            let rhythm = Rhythm {
                beat_interval: Some(beat_interval),
                ..Rhythm::default()
            };
            for _ in 0..60 {
                forest.advance(1.0 / 60.0, rhythm, active, None);
            }
            forest.travel
        };
        assert!(distance(0.32, true) > distance(0.75, true));
        assert!(distance(0.75, true) > distance(0.75, false));
        assert!(distance(0.75, false) > 0.0);
    }

    #[test]
    fn a_published_attack_causes_only_one_jump() {
        let mut forest = Forest::default();
        let first_attack = Instant::now();
        let rhythm = Rhythm {
            pulse: 0.8,
            ..Rhythm::default()
        };
        forest.advance(0.016, rhythm, true, Some(first_attack));
        assert!(forest.jump_remaining > 0.0);
        for _ in 0..30 {
            forest.advance(0.016, rhythm, true, Some(first_attack));
        }
        assert_eq!(forest.jump_remaining, 0.0);

        let next_attack = first_attack + Duration::from_millis(500);
        forest.advance(0.016, rhythm, true, Some(next_attack));
        assert!(forest.jump_remaining > 0.0);
    }

    #[test]
    fn wings_open_once_hold_at_the_apex_and_fold_before_landing() {
        for beat_interval in [0.24, 0.5, 0.8] {
            let mut forest = Forest::default();
            let rhythm = Rhythm {
                pulse: 0.8,
                beat_interval: Some(beat_interval),
                ..Rhythm::default()
            };
            let attack = Some(Instant::now());
            assert_eq!(forest.jump_pose(), None);
            forest.advance(0.0, rhythm, true, attack);

            let duration = forest.jump_duration;
            let mut previous = 0.0;
            for (phase, wing) in [
                (0.10, Wing::Up),
                (0.30, Wing::Out),
                (0.50, Wing::Out),
                (0.63, Wing::Out),
                (0.80, Wing::Down),
                (0.96, Wing::Folded),
            ] {
                forest.advance(duration * (phase - previous), rhythm, true, attack);
                let (lift, pose) = forest.jump_pose().unwrap();
                assert!(lift > 0);
                assert_eq!(pose, wing);
                previous = phase;
            }
            forest.advance(duration * 0.1, rhythm, true, attack);
            assert_eq!(forest.jump_pose(), None);
        }
    }
}
