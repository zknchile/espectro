# Espectro

Espectro is a macOS music visualizer built with Rust and GPUI. Play a song in the Music app and watch it drive a 32-band spectrum, an infinite tunnel, a rippling tribute to Apple, a 3D lake at sunset, a 3D brain with glowing clouds of activity, or a pixel-art forest with a duck that jumps on bass hits. Espectro captures the Music app's output through a private Core Audio tap and analyzes the samples in memory.

Three ambient modes animate a mountain lake, a rainy forest, and an overcast coast without capturing audio.

[Preview Audi Q3 Sportback](docs/audi-q3.mp4) with a synthetic rhythm that doubles in tempo and then stops.

[Watch the updated 3D Brain with simulated audio levels](docs/cerebro-3d.mp4). Bass, mids, and treble play in sequence for two seconds each, then together for six seconds.

![Espectro demo opening with an Audi Q3 Sportback driving through the Andes and a rotating brain with colored clouds, followed by the other eight visualization modes](docs/espectro-ten-modes.gif)

The demo opens with Audi Q3 Sportback and the updated 3D Brain, then shows the other eight modes. The music-reactive scenes use a synthetic audio signal.

## Requirements

- macOS 14.2 or later
- Rust and the Xcode Command Line Tools
- For the music-reactive modes, a song playing in the macOS Music app

## Build and run

From the repository root:

```sh
./scripts/build-app
open target/Espectro.app
```

To build and open the optimized app, run these commands.

```sh
./scripts/build-app --release
open target/Espectro-Release.app
```

Allow system audio recording if macOS prompts you. You can review the permission in **System Settings → Privacy & Security**. Click **Reconnect** (`Reconectar` in the app) if you opened Music after Espectro or changed your audio output.

To start directly in Calm Lake without opening an audio capture session, run `open -n target/Espectro.app --args --calm`.

## Visualization modes

Use the mode picker, the **Visualization** (`Visualización`) menu, or these shortcuts:

| Mode | Shortcut | What you see |
| --- | --- | --- |
| Bars (`Barras`) | `⌘1` | A spectrum with 32 logarithmically spaced frequency bands from 40 Hz to 16 kHz. |
| Tunnel (`Túnel`) | `⌘2` | An infinite tunnel that widens with the bass, speeds up on bass hits, and glows along its edges with the treble. It drifts gently during silence. |
| Tribute (`Tributo`) | `⌘3` | The Apple logo flexes like a subwoofer cone against a black background. Each outward pulse sends a ripple across the background that fades as it expands. |
| 3D Lake (`Lago 3D`) | `⌘4` | Bass raises the swells, bass hits send rings across the water, and treble brightens the reflections. The water holds still when the audio stops. |
| 3D Brain (`Cerebro 3D`) | `⌘5` | The brain makes a full turn about every 24 seconds. Bass, mids, and treble drive amber, mint green, and fuchsia clouds, respectively, across a translucent, pastel [MRI-derived brain mesh by Anderson Winkler (CC BY-SA 3.0)](native/assets/brain.md). Drag to rotate or tilt the brain. Automatic rotation resumes when you release. |
| 32-bit Forest (`Bosque 32 bits`) | `⌘6` | A centered duck waddles through five pixel-art layers with a 32-bit-era style. The scenery scrolls to the estimated beat, and the duck jumps and flaps its wings on bass hits. The forest keeps moving slowly in silence. |
| Calm Lake (`Lago en calma`) | `⌘7` | A fixed view of a mountain lake with gentle ripples in the water. |
| Forest After the Rain (`Bosque después de la lluvia`) | `⌘8` | A fixed, photographic view of a wet forest path with drifting mist, light rain, and ferns that dip when drops land. |
| Overcast Coast (`Costa en un día nublado`) | `⌘9` | A fixed, photographic view of an overcast beach with low surf advancing and receding over pale sand. |
| Audi Q3 Sportback | `⌘0` | The Andes, lakeside trees and guardrail scroll at different speeds. Passing pines and sky reflect across the hood, windshield, side windows and doors. Tempo and bass drive the scenery and wheels, beats send light across the asphalt, and treble brightens the LEDs. |

Audio capture is suspended across all three silent modes. Calm Lake uses the [AKS Monitor background](https://monitor.azure.serviciostisal.cl/assets/images/lake-mountains.webp).

When 3D Lake is still, it reuses the last completed Metal frame at the current size.

The foreground animation targets 60 FPS, including in Low Power Mode. Background and thermal limits still apply. Bars, 3D Lake and Audi Q3 reduce redraws after three seconds without a signal and check for returning audio on display ticks.

Audi Q3, Tunnel, Tribute and the four lake, forest and coast scenes render up to the display’s native pixel size within a 4096 × 2560 limit. Each scene adapts independently using completed Metal command timings. Sustained GPU pressure lowers this limit in steps to the original 1280 × 800 cap. After 120 samples the renderer estimates the cost of the next resolution and increases it when the estimate is below 8.5 ms. Metal prepares the Audi and mountain textures once at double size using cubic interpolation with limited sharpening. Effects stay enabled at every step.

## Audio diagnostics

With a song playing in Music, run:

```sh
./scripts/build-app --probe
./target/Espectro-Diagnostico.app/Contents/MacOS/espectro --probe
```

The probe measures five seconds of audio and reports the sample rate, the number of samples received, and the peak amplitude. It exits with status 0 when it detects an audible signal.

## Implementation

Rust handles the window and audio analysis. Accelerate's vDSP computes the spectrum. Objective-C bridges the Core Audio tap and the Metal effects that GPUI displays in every visualization mode. Metal draws the spectrum's segments and peaks, shades the folded brain mesh and blends the clouds, and composes the forest's cached pixel-art layers. Rust simulates the brain impulses, the forest's beat-driven scrolling, and the duck's motion. Bars, 3D Brain, and 32-bit Forest can also draw on a GPUI canvas if Metal is unavailable. The project pins the community distribution of GPUI to version 1.28.1.

Run the tests with:

```sh
cargo test --locked
```
