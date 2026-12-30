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

## Dos cámaras a la vez, 1080p a 60 fps

Medido con `AVCaptureMultiCamSession`, dos salidas de video y dos de foto. En todas: 59.97 a 59.99 fps y 0 perdidos en ambas cámaras durante 9 s, y costo de hardware menor a 0.7. Lo que decide es el costo térmico estimado por iOS (`systemPressureCost`): arriba de 1 no se sostiene.

| Formatos | Estabilización | Costo térmico |
|---|---|---|
| Ambos sin binning, 1× | Cinemática | 2.02 |
| Ambos sin binning, .5 | Cinemática | 2.35 |
| Ambos sin binning, 1× | Ninguna | 1.07 |
| **Frontal con binning, 1×** | **Cinemática** | **0.87** |
| **Frontal con binning, .5** | **Cinemática** | **0.93** |
| Ambos con binning, 1× | Cinemática | 0.44 |

Se usa la frontal con binning: va en el recuadro pequeño y la trasera conserva su calidad. Conectar las salidas de foto no cambia el costo.

**Fotos en dual:** disparar ambas cámaras al mismo tiempo cierra el servicio de cámara de iOS 27.3 (`cameracaptured`, error -11819) tras unas 15 fotos. Una tras otra: 84 fotos seguidas mientras se graba, sin caídas y con 0 fotogramas perdidos.

**Cinco minutos seguidos:** 59.97 fps, 18 002 fotogramas, 2 perdidos y presión térmica nominal de principio a fin.

**Retraso de la estabilización:** cada fotograma llega cerca de medio segundo tarde. Por eso el inicio, la pausa y el fin se deciden por marca de tiempo.

## Orientación

El sensor frontal del iPhone 17 está montado en vertical: con el iPhone de pie necesita 0° y las cámaras traseras 90°. `RotationCoordinator` informó 0° (horizontal) para la trasera con el iPhone inclinado hacia arriba, así que la orientación se toma del acelerómetro.

## Cinemático

| Cámara | Resolución | fps | Zoom del dispositivo | Apertura |
|---|---|---|---|---|
| Trasera dual virtual | 1080p y 4K | 24 a 30 | 2 a 6 (1× a 3× en pantalla) | f/2 a f/16, inicial 2.8 |
| Frontal ultra gran angular | 1080p y 4K | 24 a 30 | Solo 1 | f/2 a f/16, inicial 4.5 |

Las cámaras gran angular y ultra gran angular traseras por separado no lo admiten.

## Velocidad de reproducción (confirmado en Fotos)

Con `full-frame-rate-playback-intent=1` el clip se ve a velocidad normal; sin la marca, en cámara lenta.

## Fotos

Medido con el preajuste `.photo` y calidad máxima.

| Cámara | Tamaños que entrega | Profundidad | Zoom con profundidad |
|---|---|---|---|
| Trasera dual virtual | 12 MP; 24 MP en diferido | Sí | 2 a 6 (1× a 3× en pantalla) |
| Gran angular y ultra gran angular traseras | 12 y 48 MP | No | |
| Frontal ultra gran angular | 12 MP; 18 MP en diferido; proporción 3:4 o 4:3 | Sí | 1 a 1.58 |
| TrueDepth | 12 MP | Sí | 1 a 1.3 |

- **24 y 18 MP** solo salen con `isAutoDeferredPhotoDeliveryEnabled`: la app recibe una foto provisional de 12 MP y Fotos termina la grande. Sin esa opción, iOS entrega 12 MP aunque se pidan 24.
- **Tiempo por foto:** 12 MP en 0.9 a 1.9 s con calidad máxima; 48 MP en 1.2 a 1.4 s.
- **Ráfaga** con prioridad de velocidad: casi todas en 0.14 s; una tardó 2.25 s. En la app: 12 fotos en 3 s.
- **Retrato:** Fotos rechaza (error 3300) guardar original, desenfocada y ajuste en un solo elemento. Se guarda la imagen ya desenfocada.
- **Seguimiento de enfoque de iOS 27:** ninguno de los 325 formatos lo admite.

## Cámara lenta y video espacial

| Clip | FPS efectivos | Perdidos | Nota |
|---|---|---|---|
| 1080p 240, sin estabilizar | 239.48 | 0 | iOS solo ofrece HEVC |
| 1080p 240, estabilización estándar | 239.49 | 0 | La cinemática no existe a 240 |
| Espacial 1080p 30 | 30.00 | 0 | Cámara dual virtual, estabilización cinemática |
| 1080p 120, cámara frontal | 119.97 | 0 | La frontal no llega a 240 |
| 1080p 120 con salida de metadatos | 119.95 | 0 | |

**Time-lapse a 15×:** 20 s reales dan 40 fotogramas (1.3 s de video a 30 fps). Al volver a VIDEO normal, 1080p a 120 fps sigue en 119.95 sin pérdidas.

**FPS automáticos:** a 60 fps y con poca luz, iOS bajó a 24. Al apagarlos vuelve a 60.00 sin pérdidas.

## Sonido

| Ajuste | Canales por pista |
|---|---|
| Espacial | 4 y 2 |
| Estéreo | 2 |
| Mono | 1 |

## Pendiente

- Clip de 5 minutos a 120 fps con una cámara.
- `scripts/verify-clip.sh` sobre los clips nuevos con una escena en movimiento: con la imagen quieta u oscura marca duplicados.
