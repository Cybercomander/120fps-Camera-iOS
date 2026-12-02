# 120FPSCamera

Aplicación nativa para iOS enfocada en la grabación de video a **120 FPS reales**, utilizando la cámara principal de dispositivos iPhone compatibles.

El proyecto busca aprovechar las capacidades de captura de AVFoundation para ofrecer grabación de video a alta frecuencia de fotogramas, con resolución Full HD (1080p), codificación H.264 y reproducción a velocidad normal.

---

## 1. Objetivo del proyecto

Desarrollar una aplicación de cámara nativa para iOS que permita grabar video a 120 FPS en dispositivos compatibles, priorizando la simplicidad, el rendimiento y el control de los parámetros de captura.

El objetivo inicial es conseguir en un iPhone 17 estándar una configuración de grabación equivalente a la que actualmente permite Blackmagic Camera:

- Resolución: 1920 × 1080 (Full HD).
- Frecuencia de captura: 120 FPS.
- Códec: H.264.
- Velocidad de reproducción: normal (1×).
- Cámara: principal trasera Fusion de 26 mm.

La aplicación utilizará las API públicas de Apple, sin modificaciones del sistema operativo, jailbreak ni dependencias de aplicaciones externas.

**Objetivo principal:** comprobar que AVFoundation permite configurar y mantener una captura de video a 1080p y 120 FPS en el iPhone 17 estándar.

## 2. Características principales

### Versión inicial (MVP)

- [x] Definición de arquitectura y stack tecnológico.
- [x] Diseño inicial de la estructura del proyecto.
- [ ] Detección automática de formatos de cámara compatibles.
- [ ] Selección de resolución 1920 × 1080.
- [ ] Configuración de captura a 120 FPS.
- [ ] Vista previa de cámara en tiempo real.
- [ ] Grabación de video mediante AVFoundation.
- [ ] Codificación H.264.
- [ ] Reproducción normal a 120 FPS.
- [ ] Guardado de videos en la biblioteca de Fotos.
- [ ] Verificación de resolución, códec y frecuencia real del video.

### Características futuras

- Selección de 30, 60 y 120 FPS según compatibilidad del dispositivo.
- Selección de cámara y lente.
- Control manual de exposición.
- Control de ISO y velocidad de obturación.
- Enfoque manual.
- Balance de blancos.
- Indicadores de temperatura y rendimiento.
- Detección de pérdida de fotogramas.
- Compatibilidad automática con diferentes modelos de iPhone.

## 3. Características técnicas

| Parámetro | Configuración |
|---|---|
| Plataforma | iOS |
| Dispositivo de referencia | iPhone 17 estándar |
| Cámara principal | Fusion de 26 mm |
| Resolución objetivo | 1920 × 1080 |
| Frecuencia objetivo | 120 FPS |
| Intervalo por fotograma | 1/120 segundos |
| Códec de video | H.264 |
| Contenedor | MOV |
| Reproducción | Velocidad normal (1×) |
| Framework de captura | AVFoundation |
| Interfaz | SwiftUI |

### Configuración de captura

La aplicación utilizará `AVCaptureDevice` para consultar los formatos disponibles de la cámara.

Se buscará un formato que cumpla las siguientes condiciones:

- Resolución de 1920 × 1080.
- Frecuencia máxima y mínima compatible con 120 FPS.
- Compatibilidad con la cámara principal trasera.

Una vez identificado, se configurará mediante:

- `AVCaptureDevice.activeFormat`
- `AVCaptureDevice.activeVideoMinFrameDuration`
- `AVCaptureDevice.activeVideoMaxFrameDuration`

El intervalo de captura se establecerá en:

```swift
let frameDuration = CMTime(
    value: 1,
    timescale: 120
)
```

La aplicación no asumirá que todos los dispositivos admiten esta configuración. Consultará dinámicamente los formatos expuestos por AVFoundation.

**Nota:** la disponibilidad del formato y su configuración no garantizan por sí solas 120 fotogramas únicos por segundo en el archivo final. La frecuencia efectiva deberá comprobarse mediante las marcas de tiempo del video grabado.

## 4. Stack tecnológico

| Tecnología | Uso |
|---|---|
| Swift | Lenguaje principal |
| SwiftUI | Interfaz de usuario |
| AVFoundation | Captura y configuración de cámara |
| AVFoundation Capture | Gestión de sesiones y dispositivos |
| AVCaptureSession | Administración del flujo de captura |
| AVCaptureDevice | Configuración de formatos y FPS |
| AVCaptureMovieFileOutput | Grabación de video |
| H.264 | Codificación de video |
| CoreMedia | Gestión de tiempos y formatos multimedia |
| Combine | Gestión de estados reactivos |
| Xcode | Entorno de desarrollo |
| FFmpeg / FFprobe | Inspección y validación de videos |
| Git / GitHub | Control de versiones |

## 5. Arquitectura del proyecto

Se utilizará una arquitectura modular sencilla, separando la interfaz de usuario y los servicios responsables de la captura y grabación.

```text
120FPSCamera/
│
├── App/
│   └── CameraApp.swift
│
├── Models/
│   └── CameraConfiguration.swift
│
├── Services/
│   ├── CameraManager.swift
│   ├── CaptureService.swift
│   └── RecordingService.swift
│
├── Views/
│   ├── CameraView.swift
│   └── CameraPreview.swift
│
├── Resources/
│   └── Assets.xcassets
│
├── README.md
└── LICENSE
```

### Responsabilidades de los componentes

**CameraApp.swift**

Punto de entrada de la aplicación.

**CameraManager.swift**

Coordina el funcionamiento general de la cámara, permisos, estados y configuración.

**CaptureService.swift**

Gestiona `AVCaptureSession`, detección de formatos y configuración de frecuencia de captura.

**RecordingService.swift**

Administra la grabación, codificación H.264 y generación de archivos de video.

**CameraConfiguration.swift**

Define los parámetros de grabación y las configuraciones disponibles.

**CameraView.swift**

Contiene la interfaz principal de la aplicación.

**CameraPreview.swift**

Integra `AVCaptureVideoPreviewLayer` con SwiftUI para mostrar la imagen de la cámara.

## 6. Requisitos de desarrollo

### Hardware

- Mac con Apple Silicon M3 o superior.
- iPhone 17 estándar como dispositivo de referencia.
- Cable USB-C para conexión y depuración.

### Software

- macOS compatible con la versión instalada de Xcode.
- Xcode actualizado.
- Swift.
- iOS 17 o superior como objetivo inicial de despliegue.
- Cuenta Apple para firma y ejecución en dispositivo físico.

### Herramientas adicionales

FFmpeg y FFprobe para analizar los archivos generados.

Instalación mediante Homebrew:

```bash
brew install ffmpeg
```

## 7. Plan de desarrollo

### Fase 1 — Prueba de concepto

Objetivo: comprobar la disponibilidad de captura a 1080p y 120 FPS.

- Crear el proyecto en Xcode.
- Configurar permisos de cámara.
- Consultar los formatos disponibles.
- Identificar formatos compatibles con 120 FPS.
- Seleccionar el formato adecuado.
- Configurar el intervalo de captura.
- Mostrar la vista previa.

### Fase 2 — Motor de grabación

Objetivo: generar archivos de video con las características deseadas.

- Implementar `AVCaptureMovieFileOutput`.
- Configurar codificación H.264.
- Iniciar y detener grabaciones.
- Gestionar errores.
- Validar la frecuencia efectiva de captura.

### Fase 3 — Interfaz y almacenamiento

Objetivo: construir una aplicación funcional.

- Diseñar la interfaz con SwiftUI.
- Incorporar controles de grabación.
- Mostrar resolución y FPS.
- Guardar videos en Fotos.
- Gestionar permisos de almacenamiento y biblioteca multimedia.

### Fase 4 — Compatibilidad y distribución

Objetivo: preparar la aplicación para otros dispositivos y su publicación.

- Detectar formatos compatibles dinámicamente.
- Adaptar configuraciones según el hardware.
- Optimizar rendimiento y consumo energético.
- Gestionar temperatura y pérdida de fotogramas.
- Realizar pruebas en dispositivos físicos.
- Preparar firma, archivo de distribución y publicación en App Store.

## 8. Validación de grabaciones

La validación técnica será una parte fundamental del proyecto.

Se utilizará FFprobe para inspeccionar los archivos generados:

```bash
ffprobe -v error \
-select_streams v:0 \
-count_frames \
-show_entries stream=codec_name,width,height,r_frame_rate,avg_frame_rate,nb_read_frames \
-of default=noprint_wrappers=1 \
Video120FPS.mov
```

### Resultados esperados

```text
codec_name=h264
width=1920
height=1080
r_frame_rate=120/1
avg_frame_rate=120/1
```

También se analizarán las marcas de tiempo de presentación de cada fotograma para detectar pérdidas, duplicaciones y variaciones en la frecuencia efectiva.

### Criterios de aceptación del MVP

- Video de resolución 1920 × 1080.
- Codificación H.264.
- Captura efectiva de 120 FPS.
- Reproducción a velocidad normal.
- Ausencia de duplicaciones artificiales de fotogramas.
- Archivo reproducible en dispositivos Apple.

## 9. Limitaciones y consideraciones

- La disponibilidad de 120 FPS depende del hardware y los formatos expuestos por iOS.
- No todos los modelos de iPhone admitirán 1080p a 120 FPS mediante la misma configuración.
- La frecuencia de captura puede verse afectada por temperatura y condiciones de funcionamiento.
- La vista previa no necesariamente representa la frecuencia efectiva del archivo final.
- La configuración de 120 FPS no implica automáticamente que el sistema pueda mantenerla durante grabaciones prolongadas.
- La aplicación será independiente de la aplicación Cámara original de Apple.
- Se utilizarán API públicas para facilitar la compatibilidad y distribución en App Store.

## 10. Referencias oficiales

- [Apple Developer — AVFoundation](https://developer.apple.com/documentation/avfoundation)
- [Apple Developer — AVCaptureDevice](https://developer.apple.com/documentation/avfoundation/avcapturedevice)
- [Apple Developer — AVCaptureSession](https://developer.apple.com/documentation/avfoundation/avcapturesession)
- [Apple Developer — AVCaptureMovieFileOutput](https://developer.apple.com/documentation/avfoundation/avcapturemoviefileoutput)
- [Apple Developer — SwiftUI](https://developer.apple.com/documentation/swiftui)
- [Apple Developer — AVCam Sample Project](https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app)

---

## 11. Estado actual del proyecto

**Versión:** 0.1.0 — Initial Development

**Estado:** En desarrollo.

**Dispositivo de referencia:** iPhone 17 estándar.

**Prioridad actual:** verificar la disponibilidad y configuración de captura 1080p a 120 FPS mediante AVFoundation.

**Próximo objetivo:** completar la primera prueba de concepto y validar la captura en un dispositivo físico antes de implementar el motor de grabación.

---

Desarrollado como proyecto independiente de software para explorar las capacidades de captura de video de iOS mediante tecnologías nativas de Apple.
