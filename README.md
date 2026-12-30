# 120FPSCamera

Aplicación nativa para iOS enfocada en la grabación de video a **120 FPS reales**, utilizando la cámara principal de dispositivos iPhone compatibles.

El proyecto busca aprovechar las capacidades de captura de AVFoundation para ofrecer grabación de video a alta frecuencia de fotogramas, con resolución Full HD (1080p), codificación H.264 y reproducción a velocidad normal.

---

## 1. Objetivo del proyecto

Desarrollar una aplicación de cámara nativa para iOS que permita grabar video a 120 FPS en dispositivos compatibles, priorizando la simplicidad, el rendimiento y el control de los parámetros de captura.

El objetivo inicial es conseguir en un iPhone 17 estándar una configuración de grabación equivalente a la que actualmente permite Blackmagic Camera:

- Resolución: 1920 × 1080 (Full HD).
- Frecuencia de captura: 120 FPS.
- Códec: H.264.
- Velocidad de reproducción: normal (1×).
- Cámara: principal trasera Fusion de 26 mm.

La aplicación utilizará las API públicas de Apple, sin modificaciones del sistema operativo, jailbreak ni dependencias de aplicaciones externas.

**Objetivo principal:** comprobar que AVFoundation permite configurar y mantener una captura de video a 1080p y 120 FPS en el iPhone 17 estándar.

## 2. Características principales

### Disponible en esta versión

- [x] Grabación en 1080p H.264 a 120 FPS, con reproducción a velocidad normal en Fotos.
- [x] 720p, 1080p y 4K; 24, 25, 30, 60 y 120 FPS; H.264, HEVC y HDR, según lo que admita el iPhone.
- [x] Lentes .5× y 1×, zoom hasta 6× con botones, pellizco y dial, y cámara frontal.
- [x] Enfoque y exposición por toque, con bloqueo y ajuste al arrastrar.
- [x] Flash, modo Acción, pausa y foto mientras se graba.
- [x] Captura dual: cámara trasera y frontal a la vez en un solo video 1080p a 60 FPS, estabilizado y con audio estéreo. El recuadro se arrastra a cualquier esquina, también al grabar.
- [x] FOTO: 12, 24 y 48 MP; Live; Retrato con apertura; relación 4:3, 16:9 y 1:1; macro; temporizador de 3, 5 y 10 s; ráfaga al mantener presionado; encuadre automático, vertical u horizontal en la cámara frontal, y lectura de códigos QR.
- [x] VIDEO: además del normal, cámara lenta a 240 y 120 FPS, time-lapse de 15× a 120× y video espacial, en el control **TIPO**.
- [x] Fotos en captura dual con ambas cámaras.
- [x] Modo CINE a 24, 25 y 30 FPS, con apertura de f/2 a f/16, recuadros de sujetos y enfoque por toque.
- [x] AJUSTES: HEIF o JPEG, corrección de lente, sonido espacial, estéreo o mono, reducción de viento, zoom de audio, estabilización mejorada, bloqueo de balance de blancos, FPS automáticos, cuadrícula, nivel, espejo, ubicación y aviso de lente sucio.
- [x] Botón Control de Cámara: abre la app, también con el iPhone bloqueado, y controla grabación, zoom, exposición y FPS.
- [x] Medición de FPS reales y fotogramas perdidos de cada video.
- [x] Conservación del video ante llamadas, bloqueo, calor, poco espacio o cierre de la app.

A 120 FPS el iPhone 17 no admite 4K, HDR ni Acción: la app los atenúa o baja a 60 FPS y lo avisa. Las mediciones están en [docs/iphone17-capacidades.md](docs/iphone17-capacidades.md).

Si dos ajustes de FOTO no son compatibles, gana el último que se toca y un aviso dice cuál se apagó.

### Límites de FOTO y VIDEO

- 24 MP (18 en la frontal) solo salen en 4:3: la app guarda una versión provisional y Fotos la termina.
- 48 MP usa cada lente por separado: sin macro, Live ni Retrato. Con poca luz, iOS entrega 12 MP y la app lo avisa.
- Retrato guarda la foto ya desenfocada: el efecto no se puede quitar en Fotos y la vista previa no lo muestra.
- El time-lapse se guarda a 30 FPS y sin sonido. El video espacial se graba con el iPhone en horizontal.

### Funciones del iPhone que no se integran

| Función | Motivo |
|---|---|
| Teleobjetivo 4× y 8×, 4K a 120 FPS, ProRAW, ProRes, Log y Genlock | Exclusivas del iPhone 17 Pro |
| Modo noche manual, panorámica, Estilos Fotográficos y luces de retrato | Sin API pública |
| Foto espacial | Sin captura directa para otras apps |
| Seguimiento de enfoque fuera de CINE | Ningún formato del iPhone 17 lo admite |
| Ráfaga agrupada en Fotos | Sin API pública: las fotos se guardan sueltas |

### Abrir la app con el botón Control de Cámara

1. Instala la app y ábrela una vez.
2. Entra a **Ajustes > Cámara > Control de Cámara** y elige **120 FPS**.

Con el iPhone bloqueado, los videos se guardan en Fotos. Si iOS cierra la cámara antes de guardarlos, la app los recupera al abrirla.

### Características futuras

- CINE, 4K y HDR en captura dual.
- Control manual de ISO, velocidad de obturación, enfoque y balance de blancos.
- Pruebas en otros modelos de iPhone.

## 3. Características técnicas

| Parámetro | Configuración |
|---|---|
| Plataforma | iOS |
| Dispositivo de referencia | iPhone 17 estándar |
| Cámara principal | Fusion de 26 mm |
| Resolución objetivo | 1920 × 1080 |
| Frecuencia objetivo | 120 FPS |
| Intervalo por fotograma | 1/120 segundos |
| Códec de video | H.264 |
| Contenedor | MOV |
| Reproducción | Velocidad normal (1×) |
| Framework de captura | AVFoundation |
| Interfaz | SwiftUI |

### Configuración de captura

La aplicación utilizará `AVCaptureDevice` para consultar los formatos disponibles de la cámara.

Se buscará un formato que cumpla las siguientes condiciones:

- Resolución de 1920 × 1080.
- Frecuencia máxima y mínima compatible con 120 FPS.
- Compatibilidad con la cámara principal trasera.

Una vez identificado, se configurará mediante:

- `AVCaptureDevice.activeFormat`
- `AVCaptureDevice.activeVideoMinFrameDuration`
- `AVCaptureDevice.activeVideoMaxFrameDuration`

El intervalo de captura se establecerá en:

```swift
let frameDuration = CMTime(
    value: 1,
    timescale: 120
)
```

La aplicación no asumirá que todos los dispositivos admiten esta configuración. Consultará dinámicamente los formatos expuestos por AVFoundation.

**Nota:** la disponibilidad del formato y su configuración no garantizan por sí solas 120 fotogramas únicos por segundo en el archivo final. La frecuencia efectiva deberá comprobarse mediante las marcas de tiempo del video grabado.

## 4. Stack tecnológico

| Tecnología | Uso |
|---|---|
| Swift | Lenguaje principal |
| SwiftUI | Interfaz de usuario |
| AVFoundation | Captura y configuración de cámara |
| AVFoundation Capture | Gestión de sesiones y dispositivos |
| AVCaptureSession | Administración del flujo de captura |
| AVCaptureDevice | Configuración de formatos y FPS |
| AVCaptureMovieFileOutput | Grabación de video con una cámara |
| AVCapturePhotoOutput | Fotos, Live y Retrato |
| AVCaptureMultiCamSession y AVAssetWriter | Captura dual y time-lapse |
| Core Image y Metal | Unión de ambas cámaras, recorte y desenfoque |
| Core Motion y Core Location | Nivel, orientación y ubicación |
| LockedCameraCapture y WidgetKit | Cámara con el iPhone bloqueado y su control |
| H.264 | Codificación de video |
| CoreMedia | Gestión de tiempos y formatos multimedia |
| Observation | Estado observable de la interfaz |
| Xcode | Entorno de desarrollo |
| FFmpeg / FFprobe | Inspección y validación de videos |
| Git / GitHub | Control de versiones |

### Reproducción a velocidad normal

Fotos y QuickTime reproducen en cámara lenta los videos de alta frecuencia. Los clips de más de 60 FPS llevan la marca pública `quickTimeMetadataFullFrameRatePlaybackIntent = 1`, que pide velocidad normal.

## 5. Arquitectura del proyecto

SwiftUI → `CameraModel` (estado observable) → `CameraEngine`, con un motor activo a la vez: `CaptureService` (una cámara) o `DualCaptureService` (dos). La app y la extensión de pantalla bloqueada usan el mismo código de `CameraCore`.

```text
120fps-Camera-iOS/
├── 120fps-Camera-iOS/
│   └── _20fps_Camera_iOSApp.swift   Punto de entrada
├── CameraCore/
│   ├── CameraModel.swift            Estado de la interfaz y ciclo de grabación
│   ├── Models/                      Ajustes, estados, selección de formato y zoom
│   ├── Services/                    Captura, medición y guardado de clips
│   └── Views/                       Pantalla principal, paneles, dial y revisión
├── CaptureIntent/                   Intent y ajustes compartidos con la extensión
├── CameraControlWidget/             Control para el botón
├── LockedCapture/                   Cámara con el iPhone bloqueado
└── 120fps-Camera-iOSTests/          Pruebas y formatos reales de un iPhone 17
docs/                                Mediciones y plan de desarrollo
scripts/verify-clip.sh               Verificación independiente de un video
```

## 6. Requisitos de desarrollo

### Hardware

- Mac con Apple Silicon M3 o superior.
- iPhone 17 estándar como dispositivo de referencia.
- Cable USB-C para conexión y depuración.

### Software

- macOS compatible con la versión instalada de Xcode.
- Xcode actualizado.
- Swift.
- iOS 27.3 o superior.
- Cuenta Apple para firma y ejecución en dispositivo físico.

### Herramientas adicionales

FFmpeg y FFprobe para analizar los archivos generados.

Instalación mediante Homebrew:

```bash
brew install ffmpeg
```

## 7. Pruebas

En Xcode, `⌘U` sobre el simulador o el iPhone. Las pruebas de la cámara real solo corren en un iPhone desbloqueado y tardan unos diez minutos.

El plan de grabación a 120 FPS está en [docs/superpowers/plans/2026-12-29-camara-120fps.md](docs/superpowers/plans/2026-12-29-camara-120fps.md) y el de captura dual, FOTO y CINE en [docs/superpowers/plans/2026-12-29-captura-dual.md](docs/superpowers/plans/2026-12-29-captura-dual.md). El de los ajustes por modo está en [docs/superpowers/plans/2026-12-29-ajustes-camara.md](docs/superpowers/plans/2026-12-29-ajustes-camara.md).

## 8. Validación de grabaciones

El script comprueba códec, resolución, FPS efectivos, fotogramas perdidos y duplicados a partir de las marcas de tiempo:

```bash
scripts/verify-clip.sh Video120FPS.mov
scripts/verify-clip.sh CapturaDual.mov 60
```

La detección de duplicados necesita una escena en movimiento.

### Criterios de aceptación del MVP

- Video de resolución 1920 × 1080.
- Codificación H.264.
- Captura efectiva de 120 FPS.
- Reproducción a velocidad normal.
- Ausencia de duplicaciones artificiales de fotogramas.
- Archivo reproducible en dispositivos Apple.

## 9. Limitaciones y consideraciones

- La disponibilidad de 120 FPS depende del hardware y los formatos expuestos por iOS.
- No todos los modelos de iPhone admitirán 1080p a 120 FPS mediante la misma configuración.
- La frecuencia de captura puede verse afectada por temperatura y condiciones de funcionamiento.
- La vista previa no necesariamente representa la frecuencia efectiva del archivo final.
- La configuración de 120 FPS no implica automáticamente que el sistema pueda mantenerla durante grabaciones prolongadas.
- La aplicación será independiente de la aplicación Cámara original de Apple.
- Se utilizarán API públicas para facilitar la compatibilidad y distribución en App Store.

## 10. Referencias oficiales

- [Apple Developer — AVFoundation](https://developer.apple.com/documentation/avfoundation)
- [Apple Developer — AVCaptureDevice](https://developer.apple.com/documentation/avfoundation/avcapturedevice)
- [Apple Developer — AVCaptureSession](https://developer.apple.com/documentation/avfoundation/avcapturesession)
- [Apple Developer — AVCaptureMovieFileOutput](https://developer.apple.com/documentation/avfoundation/avcapturemoviefileoutput)
- [Apple Developer — SwiftUI](https://developer.apple.com/documentation/swiftui)
- [Apple Developer — AVCam Sample Project](https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app)

---

## 11. Estado actual del proyecto

**Versión:** 0.1.0 — Initial Development

**Estado:** En desarrollo.

**Dispositivo de referencia:** iPhone 17 estándar.

**Verificado en el dispositivo:** 60 segundos seguidos a 119.94 FPS, sin fotogramas perdidos.

**Pendiente:** grabación continua de 5 minutos, comparación con Blackmagic Camera y preparación para App Store.

---

Desarrollado como proyecto independiente de software para explorar las capacidades de captura de video de iOS mediante tecnologías nativas de Apple.
