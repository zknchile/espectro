# Tributo · Primera revisión visual

**Objetivo.** Dar volumen al símbolo y hacer más visible el recorrido de cada onda. Se conservan la cámara fija, el fondo oscuro, el movimiento de membrana y el acceso con ⌘3.

![Versión inicial a la izquierda y revisión plateada a la derecha](tributo-comparacion.png)

Ambas capturas muestran el centro del mismo fotograma a los 1,5 segundos. El relieve procede de una copia filtrada del símbolo del sistema. Metal calcula la iluminación sobre su pendiente. La cresta recoge la luz de los agudos y la estela pierde intensidad con la distancia.

## Revisión en movimiento

En el [vídeo de prueba](tributo.mp4) se simulan cinco segundos a 100 BPM, cinco a 150 BPM y dos de silencio. La simulación avanza en pasos de 1/60 s. Se revisaron el rebote inicial, la superposición de ondas y el reposo final. Se atenuó la estela para distinguirla de la cresta.

## Mediciones en Apple M1 Pro

Se tomó uno de cada tres pasos de la secuencia a 3840 × 2160, con el arranque incluido.

| GPU, 240 muestras | Original | Revisión |
| --- | ---: | ---: |
| Media | 0,74 ms | 1,06 ms |
| Percentil 95 | 0,97 ms | 1,38 ms |
| Máximo | 1,57 ms | 4,01 ms |
| Muestras superiores a 12 ms | 0 | 0 |

En una prueba separada del renderizador nativo a 4K fijo, 2 de 720 solicitudes a 60 Hz encontraron el trabajo anterior en curso. La prueba excluye la composición de la ventana. Pasaron las 23 pruebas de Rust y la verificación de firma.

**Decisión.** Conservar el acabado plateado para probarlo en la aplicación. Queda pendiente comprobar la presentación con Música, la reanudación tras una pausa y los cambios de tamaño y modo.

[Volver a la metodología](metodologia-visualizaciones.md)

## Tributo 3 · Metal líquido

[Ver la secuencia](tributo-3.mp4) o [examinar las gotas a los 1,48 s](tributo-3.png).

El relieve se representa mediante un campo de alturas. Cada impulso aporta una onda amortiguada. La pendiente resultante desvía los reflejos de un entorno de estudio generado en Metal. Es una aproximación analítica de la superficie, sin simulación volumétrica de fluidos.

La prueba comienza con dos pulsos suaves. Desde el segundo 1,2 hay golpes fuertes. El ritmo cambia a los 5 s y la señal cesa a los 10 s. Se comprobaron el rebote, la superposición y el retorno al reposo. Para emitir gotas, el impulso de la membrana debe alcanzar 0,62 y el nivel de graves 0,50. El indicador queda asociado a la onda inicial para evitar emisiones continuas durante una nota sostenida.

El primer prototipo distribuía las gotas con demasiada regularidad. La revisión usa el contorno del símbolo para localizar el origen, varía el instante y la velocidad de salida, y calcula una trayectoria parabólica. Al caer, cada gota genera un anillo proporcional a su tamaño.

| GPU a 3840 × 2160, Apple M1 Pro, 240 muestras de la misma señal | Tributo 2 | Tributo 3 |
| --- | ---: | ---: |
| Media | 1,05 ms | 3,21 ms |
| Percentil 95 | 1,40 ms | 4,89 ms |
| Máximo | 2,63 ms | 5,61 ms |

En la prueba independiente a 60 Hz y 4K fijo se registraron 715 tiempos válidos, 4 ciclos ocupados y un ciclo inicial sin medición. La media fue de 7,09 ms y el percentil 95 de 12,32 ms. Pasaron las 24 pruebas de Rust y la verificación de firma. Queda pendiente verificar la cadencia de presentación en la ventana y calibrar el umbral con música real.

## Tributo 4 · Tensión superficial

[Recorrido completo](tributo-4.mp4) · [Detalle seis veces más lento](tributo-4-detalle.mp4)

![El metal forma un cuello, se estira, se rompe y recupera la forma esférica](tributo-4-secuencia.png)

**Objetivo.** Evitar la aparición y desaparición brusca de gotas. Se conservaron los umbrales de emisión y la misma señal de 12 segundos de Tributo 3.

El punto de unión sigue la membrana mientras se alarga la gota. Un campo de distancia combina ambas formas y estrecha el cuello hasta separarlas. Al caer, la gota pierde velocidad lateral, se ensancha y cede el reflejo a la superficie. La depresión rebota y se disipa. Es un modelo visual analítico de tensión superficial, sin resolución volumétrica del fluido.

**Revisión.** Se inspeccionaron los fotogramas 75 a 86 del primer desprendimiento y la fusión entre los fotogramas 91 y 113. Tras suavizar la llegada se limitó el cálculo a las gotas que pueden afectar cada zona, incluidos los hilos y los reflejos. Al comparar 12 fotogramas a 960 × 540 antes y después de esa optimización, solo cambió un byte en una unidad.

| Apple M1 Pro, 4K fijo, 240 muestras | Tributo 3 | Tributo 4 inicial | Tributo 4 optimizado |
| --- | ---: | ---: | ---: |
| GPU media | 2,99 ms | 3,91 ms | 2,39 ms |
| Percentil 95 | 4,45 ms | 6,42 ms | 2,94 ms |
| Máximo | 5,25 ms | 7,44 ms | 6,17 ms |

En una prueba independiente del renderizador a 60 Hz, la versión optimizada registró 719 tiempos válidos y un ciclo inicial sin medición. Ninguna de las 720 solicitudes encontró un trabajo anterior en curso. La media fue de 5,89 ms y el percentil 95 de 8,81 ms. La prueba excluye la composición de la ventana y la captura de Música.
