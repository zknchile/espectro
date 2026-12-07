# Espectro

Espectro is a macOS music visualizer built with Rust and GPUI. Play a song in the Music app and watch it drive a 32-band spectrum, an infinite tunnel, a rippling tribute to Apple, a 3D lake backed by a misty forest at sunset, or a 3D brain with a glowing neural network. Espectro captures the Music app's output through a private Core Audio tap and analyzes the samples in memory.

![Espectro demo showing the 32-band spectrum, the infinite tunnel, fading ripples around the Apple logo, waves across a 3D lake, and colored pulses traveling through a rotating 3D brain](docs/demo.gif)

The demo uses a synthetic audio signal to show Bars, Tunnel, Tribute, 3D Lake, and 3D Brain.

## Requirements

- macOS 14.2 or later
- Rust and the Xcode Command Line Tools
- A song playing in the macOS Music app

## Build and run

From the repository root:

```sh
./scripts/build-app
open target/Espectro.app
```

Allow system audio recording if macOS prompts you. You can review the permission in **System Settings → Privacy & Security**. Click **Reconnect** (`Reconectar` in the app) if you opened Music after Espectro or changed your audio output.

## Visualization modes

Use the mode picker, the **Visualization** (`Visualización`) menu, or these shortcuts:

| Mode | Shortcut | What you see |
| --- | --- | --- |
| Bars (`Barras`) | `⌘1` | A spectrum with 32 logarithmically spaced frequency bands from 40 Hz to 16 kHz. |
| Tunnel (`Túnel`) | `⌘2` | An infinite tunnel that widens with the bass, speeds up on bass hits, and glows along its edges with the treble. It drifts gently during silence. |
| Tribute (`Tributo`) | `⌘3` | The Apple logo flexes like a subwoofer cone against a black background. Each outward pulse sends a ripple across the background that fades as it expands. |
| 3D Lake (`Lago 3D`) | `⌘4` | Bass raises the swells, bass hits send rings across the water, and treble brightens the reflections. The water holds still when the audio stops. |
| 3D Brain (`Cerebro 3D`) | `⌘5` | The brain makes a full turn about every 24 seconds. Bass, mids, and treble send orange, cyan, and violet pulses along its neural network. Drag to rotate or tilt the brain. Automatic rotation resumes when you release. |

## Audio diagnostics

With a song playing in Music, run:

```sh
./scripts/build-app --probe
./target/Espectro-Diagnostico.app/Contents/MacOS/espectro --probe
```

The probe measures five seconds of audio and reports the sample rate, the number of samples received, and the peak amplitude. It exits with status 0 when it detects an audible signal.

## Implementation

Rust handles the window and audio analysis. Accelerate's vDSP computes the spectrum. Objective-C bridges the Core Audio tap and the Metal effects that GPUI displays in Tunnel, Tribute, and 3D Lake. The 3D Brain mode builds a network of connected points in Rust and draws its 3D projection on a GPUI canvas. The project pins the community distribution of GPUI to version 1.28.1.

Run the tests with:

```sh
cargo test --locked
```
