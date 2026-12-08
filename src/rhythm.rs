use std::f32::consts::TAU;

#[derive(Clone, Copy, Default)]
pub struct Rhythm {
    pub bass: f32,
    pub treble: f32,
    pub pulse: f32,
    pub attacked: bool,
    pub beat_interval: Option<f32>,
}

pub struct RhythmDetector {
    low_pass_alpha: f32,
    bass_sample: f32,
    envelope: f32,
    baseline: f32,
    previous_excess: f32,
    cooldown: f32,
    time_since_attack: f32,
    rhythm: Rhythm,
}

fn follow(old: f32, target: f32, elapsed: f32, time_constant: f32) -> f32 {
    old + (target - old) * (1.0 - (-elapsed / time_constant).exp())
}

impl RhythmDetector {
    pub fn new(sample_rate: f64) -> Self {
        Self {
            low_pass_alpha: 1.0 - (-TAU * 145.0 / sample_rate as f32).exp(),
            bass_sample: 0.0,
            envelope: 0.0,
            baseline: 0.0,
            previous_excess: 0.0,
            cooldown: 0.0,
            time_since_attack: f32::INFINITY,
            rhythm: Rhythm::default(),
        }
    }

    pub fn update(&mut self, samples: &[f32], treble: f32, elapsed: f32) -> Rhythm {
        let mut power = 0.0;
        for &sample in samples {
            self.bass_sample += (sample - self.bass_sample) * self.low_pass_alpha;
            power += self.bass_sample * self.bass_sample;
        }
        let rms = (power / samples.len().max(1) as f32).sqrt();
        let attack = if rms > self.envelope { 0.023 } else { 0.095 };
        self.envelope = follow(self.envelope, rms, elapsed, attack);
        self.baseline = follow(self.baseline, self.envelope, elapsed, 0.29);

        // A bass attack must rise above the recent envelope and clear the refractory period.
        let excess = self.envelope - self.baseline * 1.25;
        self.cooldown -= elapsed;
        self.time_since_attack += elapsed;
        if self.time_since_attack > 1.6 {
            self.rhythm.beat_interval = None;
        }
        self.rhythm.pulse *= (-elapsed / 0.17).exp();
        self.rhythm.attacked =
            self.cooldown <= 0.0 && excess > 0.003 && excess - self.previous_excess > 0.0007;
        if self.rhythm.attacked {
            let strength = (excess / (self.baseline + 0.003)).clamp(0.43, 1.0);
            self.rhythm.pulse = self.rhythm.pulse.max(strength);
            self.cooldown = 0.19;
            if (0.23..=1.1).contains(&self.time_since_attack) {
                let interval = self.time_since_attack;
                self.rhythm.beat_interval = Some(
                    self.rhythm
                        .beat_interval
                        .map_or(interval, |previous| previous + (interval - previous) * 0.24),
                );
            }
            self.time_since_attack = 0.0;
        }
        self.previous_excess = excess;
        self.rhythm.bass = (self.envelope * 26.0).sqrt().clamp(0.0, 1.0);
        self.rhythm.treble = follow(self.rhythm.treble, treble, elapsed, 0.10);
        self.rhythm
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bass_attacks_trigger_pulses_and_sustained_audio_settles() {
        let mut detector = RhythmDetector::new(48_000.0);
        let mut previous = 0.0;
        let mut attacks = Vec::new();
        let mut interval = None;
        for frame in 0..250 {
            let playing = (20..190).contains(&frame) && (frame >= 100 || frame % 40 < 26);
            let samples: [f32; 480] = std::array::from_fn(|index| {
                if playing {
                    0.09 * (TAU * 75.0 * (frame * 480 + index) as f32 / 48_000.0).sin()
                } else {
                    0.0
                }
            });
            let rhythm = detector.update(&samples, 0.0, 0.01);
            if rhythm.pulse > previous + 0.05 {
                attacks.push(frame);
            }
            assert_eq!(rhythm.attacked, attacks.last() == Some(&frame));
            if rhythm.attacked {
                interval = rhythm.beat_interval;
            }
            previous = rhythm.pulse;
        }
        assert!((0.36..0.44).contains(&interval.unwrap()));
        assert_eq!(detector.rhythm.beat_interval, None);
        assert_eq!(attacks.len(), 3, "{attacks:?}");
        for (attack, onset) in attacks.into_iter().zip([20, 40, 80]) {
            assert!((onset..=onset + 4).contains(&attack));
        }
        assert!(previous < 0.03);
    }
}
