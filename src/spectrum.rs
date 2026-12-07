use std::{f32::consts::TAU, ffi::c_void, ops::Range, ptr::NonNull};

pub const BAR_COUNT: usize = 32;
const WINDOW_SIZE: usize = 8192;
const LOW_HZ: f64 = 40.0;
const HIGH_HZ: f64 = 16_000.0;
const DFT_FORWARD: i32 = 1;

#[link(name = "Accelerate", kind = "framework")]
unsafe extern "C" {
    fn vDSP_DFT_zop_CreateSetup(
        previous: *mut c_void,
        length: usize,
        direction: i32,
    ) -> *mut c_void;
    fn vDSP_DFT_Execute(
        setup: *const c_void,
        real_input: *const f32,
        imaginary_input: *const f32,
        real_output: *mut f32,
        imaginary_output: *mut f32,
    );
    fn vDSP_DFT_DestroySetup(setup: *mut c_void);
}

pub struct Spectrum {
    setup: NonNull<c_void>,
    samples: Vec<f32>,
    window: Vec<f32>,
    real_input: Vec<f32>,
    imaginary_input: Vec<f32>,
    real_output: Vec<f32>,
    imaginary_output: Vec<f32>,
    bands: [Range<usize>; BAR_COUNT],
}

impl Spectrum {
    pub fn new(sample_rate: f64) -> Option<Self> {
        let setup = unsafe {
            NonNull::new(vDSP_DFT_zop_CreateSetup(
                std::ptr::null_mut(),
                WINDOW_SIZE,
                DFT_FORWARD,
            ))?
        };
        let upper_hz = HIGH_HZ.min(sample_rate / 2.0);
        let bin_width = sample_rate / WINDOW_SIZE as f64;
        let band_edge = |index: usize| {
            let fraction = index as f64 / BAR_COUNT as f64;
            let hz = LOW_HZ * (upper_hz / LOW_HZ).powf(fraction);
            (hz / bin_width).ceil() as usize
        };

        Some(Self {
            setup,
            samples: vec![0.0; WINDOW_SIZE],
            window: (0..WINDOW_SIZE)
                .map(|index| 0.5 - 0.5 * (TAU * index as f32 / WINDOW_SIZE as f32).cos())
                .collect(),
            real_input: vec![0.0; WINDOW_SIZE],
            imaginary_input: vec![0.0; WINDOW_SIZE],
            real_output: vec![0.0; WINDOW_SIZE],
            imaginary_output: vec![0.0; WINDOW_SIZE],
            bands: std::array::from_fn(|index| {
                let start = band_edge(index).clamp(1, WINDOW_SIZE / 2 - 1);
                let end = band_edge(index + 1).clamp(start + 1, WINDOW_SIZE / 2);
                start..end
            }),
        })
    }

    pub fn push(&mut self, samples: &[f32]) {
        let samples = &samples[samples.len().saturating_sub(WINDOW_SIZE)..];
        self.samples.copy_within(samples.len().., 0);
        self.samples[WINDOW_SIZE - samples.len()..].copy_from_slice(samples);
    }

    pub fn levels(&mut self) -> [f32; BAR_COUNT] {
        for ((output, sample), weight) in self
            .real_input
            .iter_mut()
            .zip(&self.samples)
            .zip(&self.window)
        {
            *output = sample * weight;
        }
        // Accelerate reads and writes four distinct buffers of WINDOW_SIZE floats.
        unsafe {
            vDSP_DFT_Execute(
                self.setup.as_ptr(),
                self.real_input.as_ptr(),
                self.imaginary_input.as_ptr(),
                self.real_output.as_mut_ptr(),
                self.imaginary_output.as_mut_ptr(),
            );
        }

        std::array::from_fn(|index| {
            let power = self.bands[index]
                .clone()
                .map(|bin| self.real_output[bin].powi(2) + self.imaginary_output[bin].powi(2))
                .fold(0.0_f32, f32::max);
            // A Hann window halves the coherent gain. The factor of four also
            // accounts for the negative frequencies omitted from the bars.
            let amplitude = power.sqrt() * (4.0 / WINDOW_SIZE as f32);
            let decibels = 20.0 * amplitude.max(1e-8).log10();
            ((decibels + 68.0) / 58.0).clamp(0.0, 1.0)
        })
    }
}

impl Drop for Spectrum {
    fn drop(&mut self) {
        unsafe { vDSP_DFT_DestroySetup(self.setup.as_ptr()) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn silence_and_tones_land_in_the_expected_bands() {
        let mut spectrum = Spectrum::new(48_000.0).unwrap();
        assert_eq!(spectrum.levels(), [0.0; BAR_COUNT]);

        for (frequency, expected_band) in [(100.0, 4), (1_000.0, 17), (10_000.0, 29)] {
            let tone: Vec<_> = (0..WINDOW_SIZE)
                .map(|index| 0.2 * (TAU * frequency * index as f32 / 48_000.0).sin())
                .collect();
            spectrum.push(&tone);
            let levels = spectrum.levels();
            let (loudest, level) = levels
                .iter()
                .enumerate()
                .max_by(|a, b| a.1.total_cmp(b.1))
                .unwrap();
            assert_eq!(loudest, expected_band);
            assert!(*level > 0.75);
        }
    }
}
