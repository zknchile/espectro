# Espectro

Espectro is a macOS music visualizer built with Rust and GPUI. Play a song in the Music app and watch it drive a 32-band spectrum, an infinite tunnel, a rippling tribute to Apple, a 3D lake at sunset, a 3D brain with a glowing neural network, or a pixel-art forest with a duck that jumps on bass hits. Espectro captures the Music app's output through a private Core Audio tap and analyzes the samples in memory.

Three ambient modes animate a mountain lake, a rainy forest, and an overcast coast without capturing audio.

![Espectro demo opening with Calm Lake, Forest After the Rain, and Overcast Coast, followed by 32-bit Forest, 3D Brain, Bars, Tunnel, Tribute, and 3D Lake](docs/espectro-nine-modes.gif)

The demo opens with the three ambient modes. The six music-reactive modes follow, driven by a synthetic audio signal.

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
| 3D Brain (`Cerebro 3D`) | `⌘5` | The brain makes a full turn about every 24 seconds. Bass, mids, and treble send orange, cyan, and violet pulses along its neural network. Drag to rotate or tilt the brain. Automatic rotation resumes when you release. |
| 32-bit Forest (`Bosque 32 bits`) | `⌘6` | A centered duck waddles through five pixel-art layers with a 32-bit-era style. The scenery scrolls to the estimated beat, and the duck jumps and flaps its wings on bass hits. The forest keeps moving slowly in silence. |
| Calm Lake (`Lago en calma`) | `⌘7` | A fixed view of a mountain lake with gentle ripples in the water. |
| Forest After the Rain (`Bosque después de la lluvia`) | `⌘8` | A fixed, photographic view of a wet forest path with drifting mist, light rain, and ferns that dip when drops land. |
| Overcast Coast (`Costa en un día nublado`) | `⌘9` | A fixed, photographic view of an overcast beach with low surf advancing and receding over pale sand. |

Audio capture is suspended across all three silent modes. Calm Lake uses the [AKS Monitor background](https://monitor.azure.serviciostisal.cl/assets/images/lake-mountains.webp).

When 3D Lake is still, it reuses the last completed Metal frame at the current size.

## Audio diagnostics

With a song playing in Music, run:

```sh
./scripts/build-app --probe
./target/Espectro-Diagnostico.app/Contents/MacOS/espectro --probe
```

The probe measures five seconds of audio and reports the sample rate, the number of samples received, and the peak amplitude. It exits with status 0 when it detects an audible signal.

## Implementation

Rust handles the window and audio analysis. Accelerate's vDSP computes the spectrum. Objective-C bridges the Core Audio tap and the Metal effects that GPUI displays in every visualization mode. Metal draws the spectrum's segments and peaks, projects the brain's geometry, and composes the forest's cached pixel-art layers. Rust simulates the brain impulses, the forest's beat-driven scrolling, and the duck's motion. Bars, 3D Brain, and 32-bit Forest can also draw on a GPUI canvas if Metal is unavailable. The project pins the community distribution of GPUI to version 1.28.1.

Run the tests with:

```sh
cargo test --locked
```
