# Ficha de iteración · [Efecto] · [Versión]

Copia este archivo en `docs/` con el nombre del efecto y la versión. Consulta la [metodología](metodologia-visualizaciones.md) para elegir las pruebas. Marca como «pendiente» lo que falte comprobar y como «no aplica» lo que quede fuera del efecto.

## Objetivo

- **Problema visible e instante donde se reproduce** —
- **Cambio que debería percibir el espectador** —
- **Comportamientos que deben conservarse** —
- **Criterio observable de éxito** —
- **Referencia inicial y revisión del código** —

## Condiciones de comparación

| Dato | Valor |
| --- | --- |
| Equipo, sistema, modo de energía y compilación | |
| Pantalla, ventana, escala y resolución interna | |
| Cámara, estado inicial, semilla y paso temporal | |
| Entrada, duración, cambios de ritmo y silencio | |
| Respuesta esperada en reposo y al reanudar | |
| Herramienta, comando o procedimiento para repetir la prueba | |

## Registro de cambios

Añade una fila por cambio y enlaza las capturas desde esta ficha.

| Capa e instante | Defecto e hipótesis | Cambio realizado | Antes y después | Conservar, corregir o descartar |
| --- | --- | --- | --- | --- |
| | | | | |

## Rendimiento

| Medición | Referencia | Nueva versión |
| --- | --- | --- |
| Resolución fija, muestras y tratamiento del arranque | | |
| GPU, media / percentil 95 / máximo en ms | | |
| Umbral en ms y muestras que lo superan | | |
| Ciclos ocupados / ciclos totales a 60 Hz | | |
| Resoluciones adaptativas y tiempo en cada una | | |
| Presentación en la aplicación completa | | |

## Verificación y decisión

- [ ] Revisé la composición y los detalles en el mismo fotograma.
- [ ] Revisé el movimiento, los momentos de mayor carga y la unión del ciclo.
- [ ] Comprobé la respuesta a la señal, el silencio y la reanudación, o la continuidad ambiental.
- [ ] Probé el cambio de tamaño y la salida y vuelta al modo.
- [ ] Registré el resultado de las pruebas, la compilación y la firma.
- [ ] Enlacé las evidencias y separé las mediciones de GPU de la presentación en pantalla.

**Decisión y evidencia que la respalda** —

**Regresiones, compromisos y verificaciones pendientes** —

**Siguiente mejora y cómo comprobarla** —
