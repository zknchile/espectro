# Lago 3D · Atardecer alpino

[Del atardecer a la noche a 1080p y 60 FPS](lago-3d-4.mp4) · [Demostración inicial](lago-3d.mp4) · [Metodología](metodologia-visualizaciones.md)

**Objetivo.** Dar profundidad a la orilla y mantener reconocible el reflejo del atardecer cuando coinciden varias ondas. Conservar el encuadre fijo, el atajo ⌘4, los anillos musicales y la pausa en silencio. El modo ambiental Lago en calma sigue siendo independiente.

## Comparación en el segundo 2,4

![Referencia a 1280 × 720, con la línea de árboles y el oleaje original](lago-3d-anterior.png)

![Nueva versión con cumbres nevadas, bosque y reflejos filtrados](lago-3d-atardecer.png)

El primer pase añadió montañas, nubes, bosque y bruma. El oleaje ocultaba las cumbres reflejadas y producía destellos cerca del horizonte. Se redujo la amplitud del oleaje y se filtraron los detalles que ocupan menos de un píxel. La superficie sigue desplazándose en 3D y refleja un panorama procedural fijo, generado al crear el renderizador. La panorámica de 6144 × 1536 en RGBA8 con niveles de detalle requiere unos 48 MiB.

## Prueba y resultados

Se ejecutó la simulación de Rust con pasos de 1/60 s y una señal sintética de 100 BPM durante cinco segundos, seguida de 150 BPM. Entre los segundos 8 y 10 se desactivó la señal. Los parámetros permanecieron idénticos a los del último fotograma activo y cambiaron de nuevo al reanudar la reproducción. Se revisaron la línea de agua, la superposición de anillos y el reinicio.

| GPU en Apple M1 Pro, 3840 × 2160 | Original | Atardecer alpino |
| --- | ---: | ---: |
| Media | 2,58 ms | 1,75 ms |
| Percentil 95 | 3,97 ms | 3,08 ms |
| Máximo | 8,97 ms | 3,46 ms |

La comparación usa uno de cada tres pasos, 240 muestras por versión, y mide el shader de cada fotograma. La preparación inicial del panorama se realiza por separado. En otra prueba con el renderizador nativo a 4K fijo y 60 Hz, una de las 720 solicitudes encontró la GPU ocupada, al arrancar. Se obtuvieron 598 tiempos positivos, con una media de 4,43 ms y un percentil 95 de 8,34 ms. Las solicitudes sin muestra nueva incluyen el reposo, que reutiliza la última imagen.

**Decisión.** Conservar la revisión. Pasaron las 24 pruebas de Rust, la compilación optimizada y la verificación de firma. Quedan pendientes la revisión con Música, la presentación en pantalla y la comprobación de cambios de tamaño en la aplicación.

## Lago 3D · Tercera iteración

[Vídeo a 1080p y 60 FPS](lago-3d-3.mp4) · [Captura en el segundo 2,4](lago-3d-cabana.png)

La iluminación de la cabaña y el farol se integra en la panorámica de la orilla. El agua refleja las ventanas y extiende sus destellos sobre las ondas. Dos bandadas cruzan el valle en sentidos opuestos con aleteos desfasados. En primer plano, dos capas de partículas captan la luz cálida del sol.

En el primer pase, los reflejos de las aves producían trazos oscuros al reducirse. Se atenuaron según el tamaño proyectado y el filtrado del agua. Para animar las nubes sin regenerar su textura en cada fotograma, la zona superior del canal alfa de la panorámica almacena la densidad de vapor. La inferior conserva la máscara del cielo que oculta las nubes tras las montañas.

Se repitió el mismo recorrido de 12 segundos. Las imágenes sin comprimir de los pasos 479, 480, 540 y 599 fueron idénticas. La del paso 600 cambió al reanudarse la señal. Al comparar los extremos del ciclo de animación a 960 × 540, la diferencia máxima fue de un nivel sobre 255.

| GPU en Apple M1 Pro, 240 muestras a 4K fijo | Versión anterior | Primer pase | Versión final |
| --- | ---: | ---: | ---: |
| Media | 1,68 ms | 6,66 ms | 3,46 ms |
| Percentil 95 | 2,02 ms | 6,93 ms | 3,79 ms |
| Máximo | 3,06 ms | 7,12 ms | 4,80 ms |

En la prueba del renderizador nativo a 60 Hz y 4K fijo, 8 de 720 solicitudes encontraron la GPU ocupada. Hubo 591 tiempos positivos, con una media de 7,59 ms y un percentil 95 de 10,89 ms. Las demás solicitudes incluyen la reutilización de imagen durante la pausa. Pasaron las 24 pruebas y la verificación de firma. La señal fue simulada y la medición excluye la composición de la ventana.

## Lago 3D 4.0 · Del atardecer a la noche

[Vídeo de 34 segundos](lago-3d-4.mp4) · [Atardecer](lago-3d-muelle.png) · [Noche](lago-3d-noche.png)

La brisa inclina los juncos desde la raíz y desvía el humo a medida que asciende. La barca se balancea alrededor del amarre, con un extremo del cabo fijo en el muelle. La luz del farol ayuda a distinguir la proa cuando desaparece el sol. Un borde azul mantiene visibles los juncos durante la noche.

El ciclo de luz dura unos 63 segundos de señal activa. La luna aparece sobre la cordillera y su reflejo se fragmenta sobre las ondas musicales. La escena vuelve gradualmente al atardecer. La demostración silenciosa usa una señal simulada y muestra la primera mitad del ciclo. Entre los segundos 26 y 28 se detiene la señal. Las imágenes sin comprimir de los pasos 1559, 1560, 1620 y 1679 fueron idénticas. El paso 1680 cambió. En los extremos del bucle completo del reloj, la diferencia máxima fue de un nivel sobre 255 a 960 × 540.

| Tiempo de GPU en Apple M1 Pro a 4K fijo, 340 muestras | Lago 3D 3.0 | Lago 3D 4.0 |
| --- | ---: | ---: |
| Media | 3,30 ms | 6,01 ms |
| Percentil 95 | 3,66 ms | 6,70 ms |
| Máximo | 3,81 ms | 6,84 ms |

En una prueba independiente del renderizador nativo a 4K y 60 Hz, la GPU estaba ocupada en 4 de 720 solicitudes. Los 595 tiempos positivos tuvieron una media de 8,17 ms y un percentil 95 de 10,77 ms. La prueba incluye la pausa y la reutilización de fotogramas. Excluye la composición de la ventana y la captura de audio real. Pasaron las 24 pruebas y la verificación de firma de la aplicación de distribución.
