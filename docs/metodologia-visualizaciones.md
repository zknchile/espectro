# Cómo mejorar una visualización de Espectro

Empieza por copiar la [ficha de iteración](plantilla-iteracion.md). Define un cambio que el espectador pueda percibir, guarda una referencia y decide cómo comprobarás el resultado. Una iteración termina cuando puedes mostrar qué mejoró, cuánto costó y qué sigue pendiente.

## 1. Definir la intención y conservar una referencia

- Describe en una frase qué debe atraer la mirada y qué debe permanecer estable. En Lago 3D, por ejemplo, las ondas pueden ganar detalle sin mover el horizonte.
- Elige un defecto concreto y una condición de éxito observable. Para una nave lejana, busca que las franjas se desvanezcan gradualmente al alejarse y que la silueta siga siendo legible.
- Guarda la versión inicial, una captura general, un recorte del defecto y una secuencia que lo reproduzca. Anota la revisión del código y los cambios locales que aún no estén en Git.
- Fija dispositivo, modo de energía, compilación, tamaño de ventana, escala, resolución interna, instante, cámara, semilla y señal de entrada. Al comparar dos versiones, modifica solo la variable que estás evaluando.

Si el efecto es nuevo, usa como referencia el primer prototipo que reproduzca su movimiento principal. Una imagen de inspiración sirve para acordar la dirección artística. El prototipo permite medir el cambio.

## 2. Construir y revisar por capas

Elige las filas pertinentes. Después de cada cambio, reproduce la misma secuencia, compara y corrige los defectos antes de añadir otra capa.

| Capa | Qué construir | Qué observar |
| --- | --- | --- |
| Composición | Protagonista, encuadre y contraste | ¿Se reconoce la acción principal al reducir la imagen? |
| Movimiento | Trayectoria, cámara, aceleración e inercia | ¿Hay saltos al arrancar, girar, detenerse o cerrar el ciclo? |
| Entorno | Planos de profundidad, escala y objetos secundarios | ¿El paralaje y las ocultaciones concuerdan con la posición de la cámara? |
| Materiales y luz | Superficies, sombras, reflejos y emisores | ¿La luz sigue a su fuente? ¿Los reflejos respetan juntas y marcos? |
| Respuesta musical | Una función definida para cada banda o impulso | ¿Se distingue un golpe aislado de una señal sostenida? |
| Acabado | Bordes, partículas, bruma y detalle fino | ¿Hay parpadeos, contornos dentados o elementos que distraen? |
| Rendimiento | Eliminar trabajo repetido y ajustar el coste por escena | ¿Mejoran los fotogramas más lentos sin perder el detalle acordado? |

**Adapta el criterio al estilo.** En Bosque 32 bits conserva los bordes deliberadamente pixelados y busca vibraciones entre capas. En Cerebro 3D comprueba que las nubes sigan la rotación al arrastrar y soltar. En una escena ambiental sustituye la respuesta musical por continuidad del movimiento durante una observación prolongada y comprueba que funcione sin capturar audio.

## 3. Preparar una secuencia de prueba

Para efectos musicales se puede reutilizar el recorrido de [Túnel](tunnel.mp4). A 60 muestras por segundo, avanza la simulación en pasos de 1/60 s y conserva los mismos parámetros para las dos versiones.

| Tiempo | Entrada simulada | Comprobación |
| --- | --- | --- |
| 0 a 7 s | 100 BPM, un golpe cada 36 pasos | Ataque, impulso y recuperación |
| 7 a 22 s | 150 BPM, un golpe cada 24 pasos | Cambio de ritmo, solapamiento y máxima carga |
| 22 a 24 s | Silencio | Decaimiento y estado de reposo propio del efecto |

Añade una prueba de reinicio del audio. Si las bandas controlan elementos distintos, activa graves, medios y agudos por separado antes de combinarlos. La [demostración de Cerebro 3D](cerebro-3d.mp4) ilustra este caso. Para efectos cíclicos, extiende la prueba hasta cruzar la unión del recorrido y compara los instantes inmediatamente anterior y posterior.

Una señal simulada permite repetir el movimiento. Para validar la captura, la latencia percibida y la reconexión, comprueba también la aplicación con Música. Registra por separado lo que se haya probado.

## 4. Revisar la imagen y el movimiento

1. Compara el mismo fotograma antes y después, a resolución fija. Revisa tanto la composición completa como un recorte a igual escala.
2. Reproduce el vídeo a velocidad normal para valorar el ritmo. Avanza fotograma a fotograma en los giros, cruces, destellos y transiciones.
3. Repite en ventana pequeña y a pantalla completa. Comprueba el cambio de tamaño, la salida del modo y el regreso a él.
4. Registra cada defecto con su instante, la hipótesis, la corrección y una nueva captura. Si un cambio empeora otro criterio, compara las opciones bajo las mismas condiciones.

Guarda las pruebas que respaldan la decisión en `docs/` y enlázalas desde la ficha. Los archivos de `target/` son temporales y pueden desaparecer al limpiar la compilación.

## 5. Medir el rendimiento sin confundir las pruebas

Desde la raíz del proyecto, verifica el código y genera la aplicación optimizada.

```sh
cargo fmt --check
cargo test --locked
./scripts/build-app --release
codesign --verify --strict --verbose target/Espectro-Release.app
open target/Espectro-Release.app
```

Estos comandos no generan mediciones ni capturas. Para medir, usa instrumentación de Metal o registra los tiempos que entrega el [puente nativo](../native/metal_surface.m). El [control de resolución](../src/metal_scene.rs) muestra cómo se consumen esos datos. Conserva junto a los resultados la configuración, la señal y el procedimiento de muestreo.

| Prueba | Qué mantener fijo | Qué registrar |
| --- | --- | --- |
| Coste del shader | Resolución interna, parámetros, posiciones y cantidad de muestras | Media, percentil 95, máximo y muestras por encima del presupuesto |
| Ritmo del renderizador | Solicitudes a 60 Hz con la adaptación habitual | Ciclos ocupados, resolución usada, arranque y tramos sostenidos |
| Aplicación completa | Misma ventana, pantalla, energía y fuente de audio | Intervalos de presentación, tirones, latencia, cambios de modo y de tamaño |

A 60 FPS hay **16,67 ms por fotograma** para el trabajo completo. El percentil 95 indica el tiempo que alcanza o mejora aproximadamente el 95 % de las muestras. Informa también del peor caso y separa el arranque si lo excluyes de la medida sostenida.

En el puente de Espectro, un valor positivo corresponde a un trabajo terminado, cero indica que no hay una muestra nueva y un valor negativo indica que el anterior sigue en curso. Calcula tiempos solo con valores positivos y cuenta los ciclos ocupados aparte. El vídeo exportado a 60 FPS por sí solo no acredita la fluidez de la aplicación.

**Cómo decidir.** Si los picos aparecen al entrar al modo, estudia la asignación de recursos y la resolución inicial. Si coinciden con un encuadre, aísla el coste de esa capa. Si aparecen al cambiar de resolución, revisa la frecuencia de los cambios. Vuelve a medir después de cada ajuste e indica cualquier reducción de resolución.

## 6. Decidir si se conserva la iteración

La decisión se apoya en el objetivo inicial y en las pruebas. Como referencia opcional para comparar revisiones, puntúa de 0 a 5 cada criterio aplicable. Un 0 indica que falla, un 3 que cumple lo básico con defectos visibles y un 5 que cumple lo acordado en las situaciones probadas.

| Criterio | Peso |
| --- | ---: |
| Composición y dirección artística | 20 |
| Movimiento | 15 |
| Profundidad y perspectiva | 15 |
| Materiales e iluminación | 15 |
| Respuesta musical | 15 |
| Rendimiento | 10 |
| Estabilidad técnica | 10 |

Calcula `100 × suma(peso × nota) / (5 × suma de pesos aplicables)`. Excluye solo lo que no corresponda al efecto. Si falta verificar un criterio aplicable, márcalo como pendiente. Los **85/100** propuestos son orientativos. Un bloqueo, una regresión crítica o un objetivo sin verificar requiere documentar la limitación aunque el promedio sea alto.

## Caso práctico · Túnel 6 y 7

El objetivo fue suavizar las naves y sus reflejos y reducir el coste sin eliminar tráfico, estelas ni iluminación. Se filtraron las siluetas y las marcas según su tamaño proyectado, se graduó el reflejo por distancia y rugosidad, y se compartieron cálculos de trayectoria entre píxeles vecinos.

![Recorte del mismo fotograma. Túnel 6 a la izquierda y Túnel 7 a la derecha](tunel-6-7.png)

En la cabina y las franjas del fuselaje se aprecia el cambio de contorno. El [vídeo de 24 segundos](tunnel.mp4) permite revisar los adelantamientos y la transición a silencio.

| Apple M1 Pro, 3840 × 2160, 240 muestras por versión | Túnel 6 | Túnel 7 |
| --- | ---: | ---: |
| Media de GPU | 12,26 ms | 9,77 ms |
| Percentil 95 | 14,10 ms | 11,52 ms |
| Máximo con arranque incluido | 28,76 ms | 22,35 ms |
| Muestras por encima de 12 ms | 138 | 3 |

La prueba tomó uno de cada seis pasos del recorrido. Los 12 ms corresponden al umbral de presión del controlador de Espectro. En otra prueba, con resolución adaptativa y arranque limitado a 2560 × 1600, el renderizador estuvo ocupado en 9 de 1440 ciclos. Usó 1920 × 1080 durante 1377 ciclos. La mejora permite conservar el cambio con una limitación conocida. Queda por acreditar la presentación sostenida a 60 FPS en la aplicación completa a 4K fijo.
