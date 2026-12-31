# Cerebro 3D · Red de luz

[Sinapsis](cerebro-3d-sinapsis.mp4) · [Impulsos entre hemisferios](cerebro-3d-impulsos.mp4) · [Red exterior](cerebro-3d-red.mp4) · [Versión anterior](cerebro-3d.mp4) · [Metodología](metodologia-visualizaciones.md)

## Objetivo y decisión

En el fotograma 418, el fondo plano dejaba grandes espacios vacíos a ambos lados del cerebro. La nueva red da profundidad a esos espacios y se atenúa hacia el centro para mantener visibles los pliegues y la separación entre hemisferios. Se conservan la proyección, los recorridos sobre la malla y los colores de las tres bandas. El entorno nuevo requiere Metal. La alternativa de GPUI queda intacta.

![Referencia a los 6,97 segundos](cerebro-antes.png)

![Mismo instante y cámara con la red periférica](cerebro-red.png)

## Cambios revisados

- Doce núcleos en tres planos generan 84 fibras principales y 168 ramificaciones. Las bandas modulan el color y la intensidad de los pulsos que recorren las fibras. Los agudos también iluminan 420 partículas.
- En el primer pase se perdían líneas finas y algunas ramas empezaban entre dos vértices de la fibra principal. El sombreado ahora filtra el grosor según la huella del píxel. Las bifurcaciones parten de los puntos 8 y 14 de los 24 segmentos de cada fibra.
- El desplazamiento del fondo depende de la profundidad, el giro y la inclinación. Un reloj independiente mantiene el movimiento ambiental durante el arrastre. En silencio se apagan los impulsos y continúa el giro.
- En GPU Apple, el suavizado de cuatro muestras se resuelve en memoria local de la GPU. Se conserva únicamente la imagen resuelta.

## Procedimiento y resultados

Referencia de Cerebro 3D en `96ba4e0`, con cambios locales de otras escenas. Apple M1 Pro, macOS 27.3.1, renderizador nativo compilado con Clang -O2, sin ventana. Modo de energía sin registrar. Se usó la malla original y la simulación de impulsos de Rust con semilla 8101, giro inicial de 4,48 radianes, inclinación de 0,11 y pasos de 1/60 s.

Las bandas se aislaron durante dos segundos cada una. Después se combinaron, con golpes cada 36 pasos hasta el segundo 7 y cada 24 después. Entre los segundos 10 y 13 se simuló un arrastre de −1,9 radianes con inclinación adicional máxima de 0,76. La señal se cortó del segundo 22 al 24 y se reanudó hasta el 26. Se revisaron vistas a 512 × 384, capturas a 1280 × 720 y la exportación a 1920 × 1080.

Se midió el intervalo entre inicio y fin de GPU del pase de dibujo a 3840 × 2160, con los mismos parámetros cada diez pasos. Se separó la primera muestra de las 155 siguientes.

| Tiempo de GPU | Inicial | Con red | Con red y memoria local |
| --- | ---: | ---: | ---: |
| Primer fotograma | 32,31 ms | 31,51 ms | 20,44 ms |
| Media sostenida | 10,97 ms | 11,39 ms | 11,38 ms |
| Percentil 95 sostenido | 12,75 ms | 12,26 ms | 12,38 ms |
| Máximo sostenido | 13,14 ms | 12,56 ms | 12,73 ms |
| Muestras sostenidas sobre 16,67 ms | 0 | 0 | 0 |

Se conserva el cambio por la legibilidad y el coste sostenido. El arranque excedió el presupuesto de un fotograma en las tres pruebas. Una muestra de arranque por versión es insuficiente para establecer una mejora repetible. Quedan pendientes la presentación en ventana, la conversión de color, el cambio de modo y tamaño, el arrastre manual y la captura real desde Música.

[Malla de Anderson Winkler y licencia CC BY-SA 3.0 de las imágenes y vídeos](../native/assets/brain.md). La actividad es una interpretación artística de la señal musical.

## Cerebro 3D 3.0 · Impulsos entre hemisferios

[Demostración a 1080p y 60 FPS](cerebro-3d-impulsos.mp4) · [Red exterior en la versión 2.0](cerebro-3d-red.mp4)

![Propagación a los 100 ms del golpe del segundo 7](cerebro-descarga.png)

Se conservaron los pliegues, las nubes y la red exterior. Los puntos de la malla se proyectan hacia dentro y se seleccionan por separación espacial. Con la malla actual hay 118 nodos y 233 conexiones locales. Doce puentes, cuatro por banda, enlazan ambas mitades a dos alturas. Las curvas giran con el modelo y la luz se atenúa en profundidad. La distribución es artística y no representa conexiones anatómicas medidas.

El primer pase dejaba pulsos visibles en silencio. Ahora la luz que viaja depende de la energía de cada banda y queda una red tenue en reposo. Cuando el pulso de graves sube más de 0,07 en un paso y alcanza 0,76 o más, una onda dorada parte del centro. La distancia hasta cada extremo del puente determina cuándo se ilumina el nodo. La descarga dura 340 ms. Un grave sostenido mantiene las nubes sin repetir el destello.

Se repitió el recorrido simulado de 26 segundos descrito arriba. En el segundo 7 se acelera el ritmo, del 10 al 13 se inclina el modelo, del 22 al 24 se apagan las bandas y al final vuelve la señal. La prueba de GPU usó el mismo renderizador nativo a 3840 × 2160 con los parámetros de cada décimo fotograma en ambas versiones.

| GPU Apple M1 Pro | 2.0 | 3.0 |
| --- | ---: | ---: |
| Arranque, una muestra | 27,42 ms | 16,15 ms |
| Media de las 155 muestras siguientes | 11,35 ms | 11,74 ms |
| Percentil 95 sostenido | 12,29 ms | 12,71 ms |
| Máximo sostenido | 12,62 ms | 13,09 ms |
| Muestras sostenidas sobre 16,67 ms | 0 | 0 |

Pasaron 26 pruebas, incluidas las de continuidad entre nodos, reparto de los puentes y detección de ataques fuertes. Se verificó la firma de la compilación optimizada. La prueba excluye la captura real de Música, la conversión de color y la presentación en ventana. El arrastre se simuló mediante los ángulos de cámara.

## Cerebro 3D 4.0 · Sinapsis

[Vídeo de 26 segundos](cerebro-3d-sinapsis.mp4) · [Vista completa a los 7,2 segundos](cerebro-sinapsis.png)

![Mismo encuadre del fotograma 432. Versión 3.0 a la izquierda y 4.0 a la derecha](cerebro-3-4.png)

La superficie y los halos de la versión 3.0 ocultaban parte de las conexiones cuando coincidían varias bandas. Ahora la energía combinada regula la transparencia automáticamente. Se atenúa más el tejido visto de frente que los bordes de los pliegues. El control usa una constante de tiempo de 0,48 s al aumentar la actividad y de 0,80 s al disminuir. En silencio, el tejido recupera gradualmente su aspecto inicial.

Cada puente transmite el impulso a tres nodos próximos del hemisferio receptor. Las 36 ramas avanzan desde el punto de llegada y heredan el color y el ritmo del puente. Cada llegada enciende un núcleo de luz y un anillo que se expande. El destello dura 110 ms en las conexiones locales y 155 ms en puentes y ramas. Los recorridos son una interpretación artística.

Al revisar los fotogramas 432 a 465, algunas ramas cortas se replegaban sobre el destello. Se limitó la desviación eléctrica al plano perpendicular a cada rama y se atenuó la parte de la fibra que el impulso aún no ha recorrido. Se revisaron las bandas por separado, la inclinación simulada, el silencio de los segundos 22 a 24 y la reanudación.

Se repitió la secuencia de 26 segundos con el mismo muestreo del pase de dibujo Metal a 3840 × 2160 en Apple M1 Pro. Se separó la primera muestra de las 155 siguientes.

| Tiempo de GPU | 3.0 | 4.0 |
| --- | ---: | ---: |
| Primer fotograma | 23,31 ms | 21,35 ms |
| Media sostenida | 11,63 ms | 12,47 ms |
| Percentil 95 sostenido | 12,62 ms | 13,53 ms |
| Máximo sostenido | 12,79 ms | 13,81 ms |
| Muestras sostenidas sobre 16,67 ms | 0 | 0 |

El arranque excedió el presupuesto en ambas versiones. La prueba con señal simulada excluye la captura de Música, la conversión de color y la presentación en ventana. Las pruebas automáticas cubren la distribución de las ramas y la evolución de la transparencia.
