# iPhone 17 (iPhone18,3, iOS 27.3): capacidades medidas

Medido el 29/12/2026 con una herramienta temporal (`FormatProbe`, en el historial de git): clips de 4 a 10 s, escenas en movimiento, temperatura nominal, contrastados con `scripts/verify-clip.sh`.

## A 1080p y 120 fps

| Combinación | FPS efectivos | Perdidos | Resultado |
|---|---|---|---|
| H.264 SDR (base), cámara principal | 119.94 | 0 | Funciona (~44 Mbps) |
| HEVC SDR | 119.94 | 0 | Funciona (archivo ~45 % más chico) |
| Con salida de foto conectada | 119.94 | 0 | No pierde fotogramas; no se verificó que la foto se haya tomado |
| Audio espacial | 119.94 | 0 | Funciona (pista estéreo AAC + 4 canales APAC) |
| Ultra gran angular | 119.95 | 0 | Funciona |
| Cámara frontal | 119.97 | 0 | Funciona |
| Estabilización estándar | 119.94 | 0 | Funciona |
| Estabilización cinemática | 119.94 | 0 | Funciona |

## No disponible a 120 fps

| Función | Máximo que expone iOS |
|---|---|
| HDR (HLG) 1080p | 60 fps |
| 4K | 60 fps |
| Estabilización Acción | 60 fps |
| Estabilización cinemática extendida y de baja latencia | Sin formato a 120 |
| Cámara dual virtual (cambio .5 ↔ 1× continuo) | Sin formato a 120 |
| Duración de fotograma bloqueada | No soportada |

## Consecuencias para la app

- A 120 fps cada lente se usa por separado: ".5" solo cambia cuando no se graba.
- HDR, 4K y Acción se ven atenuados a 120 fps, con el motivo.
- Intervalos: casi todos de 8.33 ms, con algunos aislados de 8.75 ms. No son pérdidas; por eso el promedio es 119.94.
- Existen formatos 1080p a 240 fps (fuera del alcance de esta versión).

## Velocidad de reproducción (confirmado en Fotos)

Con `full-frame-rate-playback-intent=1` el clip se ve a velocidad normal; sin la marca, en cámara lenta.

## Pendiente

- Clips largos (60 s y 5 min) y temperatura: verificación final.
