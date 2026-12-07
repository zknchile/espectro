# Espectro

Visualizador de escritorio para macOS. Captura la salida de **Música** con un tap privado de Core Audio y la visualiza en una ventana GPUI. Las muestras se analizan en memoria.

## Requisitos

- macOS 14.2 o posterior para el tap de Core Audio.
- Rust y las herramientas de línea de comandos de Xcode.
- Una canción reproduciéndose en la app Música.

## Diagnóstico de audio

Desde la raíz del proyecto, con una canción sonando:

```sh
./scripts/build-app --probe
./target/Espectro-Diagnostico.app/Contents/MacOS/espectro --probe
```

El diagnóstico mide durante cinco segundos. Muestra la tasa de muestreo, cuántas muestras recibió y el pico. Devuelve código 0 cuando detecta señal audible.

## Visualizador

```sh
./scripts/build-app
open target/Espectro.app
```

Usa el selector de la ventana o el menú **Visualización** para cambiar de modo:

- **Barras** (`⌘1`). Espectro en 32 bandas logarítmicas de 40 Hz a 16 kHz.
- **Túnel** (`⌘2`). Los graves ensanchan el túnel, sus ataques aceleran el avance y los agudos iluminan los bordes. El túnel mantiene un movimiento suave durante el silencio.
- **Tributo** (`⌘3`). El logo de Apple vibra sobre negro como la membrana de un subwoofer. Los golpes de bajo lo impulsan y cada expansión lanza una onda que crece y se desvanece sobre el fondo.

Si macOS pregunta por el permiso de grabación de audio del sistema, acéptalo para habilitar la captura. Puedes revisarlo en **Configuración del Sistema → Privacidad y seguridad**. Pulsa **Reconectar** si abriste Música después de Espectro o si reiniciaste la reproducción tras cambiar la salida de audio.

La ventana y el análisis están en Rust. El analizador usa vDSP en Accelerate. Los puentes Objective-C conectan el tap de Core Audio y las visualizaciones de Metal que GPUI muestra en los modos Túnel y Tributo. El proyecto fija la distribución comunitaria de GPUI en la versión 1.28.1.

```sh
cargo test --locked
```
