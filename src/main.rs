mod audio;

#[cfg(feature = "visual")]
mod bars;
#[cfg(feature = "visual")]
mod brain;
#[cfg(feature = "visual")]
mod forest;
#[cfg(feature = "visual")]
mod metal_scene;
#[cfg(feature = "visual")]
mod rhythm;
#[cfg(feature = "visual")]
mod spectrum;
#[cfg(feature = "visual")]
mod visual;

use std::{
    process::ExitCode,
    thread,
    time::{Duration, Instant},
};

fn probe() -> ExitCode {
    let mut capture = match audio::Capture::start() {
        Ok(capture) => capture,
        Err(error) => {
            eprintln!("{error}");
            return ExitCode::FAILURE;
        }
    };
    println!(
        "Tap de Música activo a {:.0} Hz. Midiendo durante 5 segundos…",
        capture.sample_rate()
    );

    let deadline = Instant::now() + Duration::from_secs(5);
    let mut samples = [0.0_f32; 8192];
    let mut frames = 0;
    let mut peak = 0.0_f32;
    while Instant::now() < deadline {
        let count = capture.read(&mut samples);
        frames += count;
        for sample in &samples[..count] {
            peak = peak.max(sample.abs());
        }
        thread::sleep(Duration::from_millis(20));
    }

    println!("Muestras recibidas: {frames}. Pico: {peak:.6}.");
    if peak > 0.0001 {
        println!("Señal de Música confirmada.");
        ExitCode::SUCCESS
    } else {
        eprintln!(
            "Sin señal audible. Comprueba la reproducción y el permiso de grabación de audio del sistema."
        );
        ExitCode::FAILURE
    }
}

fn main() -> ExitCode {
    match std::env::args().nth(1).as_deref() {
        Some("--probe") => probe(),
        #[cfg(feature = "visual")]
        Some("--calm") => visual::run(true),
        #[cfg(feature = "visual")]
        None => visual::run(false),
        #[cfg(not(feature = "visual"))]
        None => probe(),
        _ => {
            #[cfg(feature = "visual")]
            eprintln!("Uso: espectro [--probe | --calm]");
            #[cfg(not(feature = "visual"))]
            eprintln!("Uso: espectro [--probe]");
            ExitCode::FAILURE
        }
    }
}
