# Control de Cámara, Captura dual, FOTO y CINE: plan de implementación

> **Para quien lo ejecute:** usar `superpowers:executing-plans` tarea por tarea. Los pasos `- [ ]` sirven para dar seguimiento.

**Objetivo:** que "120 FPS" se pueda elegir como app del botón Control de Cámara y que grabe con ambas cámaras a la vez en 1080p a 60 fps, estabilizado y en un solo video, además de activar FOTO y CINE.

**Arquitectura:** `CameraView` → `CameraModel` → un motor activo a la vez: `CaptureService` (una cámara: video, foto, cine) o `DualCaptureService` (dos cámaras, nuevo). La pantalla y los motores se comparten con una extensión de captura que iOS abre con el iPhone bloqueado.

**Tecnología:** Swift, SwiftUI, AVFoundation (`AVCaptureMultiCamSession`, `AVAssetWriter`), Core Image sobre Metal, LockedCameraCapture, WidgetKit, AppIntents. Sin dependencias externas.

## Contexto

La app solo tiene el modo Video con una cámara. "Captura dual", CINE y FOTO ya se ven, pero solo muestran un aviso. La app no sale en Ajustes > Cámara > Control de Cámara porque no tiene extensión de captura ni control que la abra.

### Lo que encontré

| Hallazgo | Efecto |
|---|---|
| En tu iPhone 17, la trasera (1× y .5) y la frontal exponen 1080p60 para uso simultáneo, con estabilización estándar y cinemática (`iphone17-formats.json`). | 60 fps en dual es viable en papel. **Falta medir ambas a la vez** (Tarea 2). |
| En 4K, los formatos simultáneos llegan a 30 fps. | Dual queda fija en 1080p60. |
| `AVCaptureMovieFileOutput` no combina dos cámaras. | Dual necesita componer cada fotograma y escribir con `AVAssetWriter`. |
| Apple publica Cinemático hasta 30 fps. El SDK da el rango exacto por formato y exige una salida de metadatos. Cambiar `focusMode` en cine **cierra la app** con una excepción. | CINE usa su propio camino de enfoque. |
| Apple pide el `CameraCaptureIntent` en tres targets: app, control y extensión. | Se agregan dos targets. |
| Apple no documenta qué hace que una app aparezca en la lista del botón. Lo anterior es lo que piden sus guías para captura bloqueada. | Se prueba **primero** en tu iPhone (Tarea 1), antes de construir encima. |
| La extensión no tiene red, App Group, `UserDefaults` compartido ni `UIApplication.shared`. | Los ajustes viajan en `appContext` (máximo 4 KB). |

### Decisiones tuyas

- CINE es un modo aparte, con una cámara. No hay cine dentro de dual.
- Dual guarda **un video combinado**, compuesto en vivo.
- Fotos en la pestaña FOTO, y en dual con ambas cámaras, grabando o no.
- Bloqueado: la cámara completa. Lo que iOS no sostenga ahí se atenúa y ofrece abrir la app.

### Decisiones mías (corrígelas si no te gustan)

- La trasera llena el cuadro y la frontal va en un recuadro que se arrastra a cualquiera de las 4 esquinas, también al grabar.
- Una foto en dual es **una imagen combinada**, con el recuadro en el mismo lugar.
- Dual graba SDR, con audio estéreo. HDR, Acción y otros formatos se atenúan con el motivo.
- Dual vive dentro de VIDEO y se activa con el botón que ya existe.
- La app siempre abre en VIDEO; se recuerdan los demás ajustes.

### Enfoques considerados

| Enfoque | Resultado |
|---|---|
| Componer en vivo | **Elegido por ti.** Un archivo, listo al detener. |
| Grabar dos archivos y unirlos después | Descartado: espera, doble compresión y recuadro fijo. |
| Un solo motor para todo | Descartado: arriesga los 120 fps ya verificados. |

## Restricciones globales

- Rama nueva `feat/captura-dual` creada desde `feat/video-120fps`. Sin worktree. Sin push ni PR hasta que lo pidas.
- Conventional Commits en español, **sin coautoría ni mención a Claude**.
- Comentarios declarativos, sin `<summary>`, que nombren el patrón o algoritmo.
- Textos en español de México. Solo API públicas. iOS 27.3.
- Consultar soporte antes de asignar cualquier propiedad de AVFoundation: sus excepciones no se pueden atrapar en Swift.
- Un clip no se borra hasta que Fotos confirme que lo guardó.
- Lo no disponible se ve atenuado y explica por qué. Nunca se bajan los fps sin avisar.
- El video de 120 fps con una cámara no debe cambiar: `photosDoNotDropFrames` y `oneMinuteKeepsEveryFrame` deben seguir pasando.

## Lo que más fácilmente fallaría

1. Actualizar la app con ajustes guardados → se conservan, no vuelven a los de fábrica (Tarea 3).
2. Grabar en dual con el iPhone horizontal → video derecho y recuadro en su esquina (Tarea 4).
3. Pausar y reanudar en dual → sin hueco ni desfase de audio (Tarea 4).
4. Bloquear o cerrar la extensión mientras graba → el clip aparece en la app (Tarea 7).
5. Tocar para enfocar en CINE → enfoca, no se cierra la app (Tarea 6).

## Archivos

`RAIZ` = `120fps-Camera-iOS`, `CORE` = `RAIZ/CameraCore`, `TESTS` = `RAIZ/120fps-Camera-iOSTests`.

| Archivo | Responsabilidad |
|---|---|
| `CORE/` (mover con `git mv`) | `CameraModel.swift`, `Models/`, `Services/`, `Views/`. Carpeta de la app y de la extensión; evita excepciones de membresía |
| `RAIZ/CaptureIntent/OpenCameraIntent.swift` | Intent en los tres targets |
| `RAIZ/CameraControlWidget/` | Target del control |
| `RAIZ/LockedCapture/` | Target de la extensión de captura |
| `CORE/Services/CameraEngine.swift` | Protocolo común de ambos motores y controles de `AVCaptureDevice` compartidos |
| `CORE/Services/DualCaptureService.swift` | Sesión con dos cámaras |
| `CORE/Services/MovieWriter.swift` | Escritura, pausa y cierre del archivo |
| `CORE/Models/PiPLayout.swift` | Geometría pura del recuadro |
| `CORE/Services/PiPCompositor.swift` | Composición con Core Image |
| `CORE/Views/DualPreview.swift` | Vista previa de ambas cámaras |
| `project.xcproj`, `CaptureService`, `CameraModel`, `CameraConfiguration`, `FormatDescriptor`, `FormatSelector`, `CameraView`, `ControlsPanel` | Modificar |

## Pruebas

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
P="-project 120fps-Camera-iOS/120fps-Camera-iOS.xcodeproj -scheme 120fps-Camera-iOS -only-testing:120fps-Camera-iOSTests"
xcodebuild test ${=P} -destination "platform=iOS Simulator,name=iPhone 17,OS=27.3" -derivedDataPath "$TMPDIR/dd-sim"
xcodebuild test ${=P} -destination "id=UDID_DEL_IPHONE" -derivedDataPath "$TMPDIR/dd-iphone" -allowProvisioningUpdates
```

Ambas corren al mismo tiempo porque usan carpetas separadas. Las pruebas de cámara van en serie dentro del iPhone, en una sola suite `RealCameraTests` con `.serialized`: dos sesiones se quitan la cámara. Cada tarea termina con ambas en verde y un commit.

---

## Tareas

### Tarea 1: Aparecer en la lista del botón (decide si la parte 1 es viable)

**Produce:** `struct OpenCameraIntent: CameraCaptureIntent`, targets `CameraControlWidget` y `LockedCapture`, condición de compilación `CAPTURE_EXTENSION`.

- [ ] Crear la rama y guardar este plan en `docs/superpowers/plans/2026-12-29-captura-dual.md`.
- [ ] Mover a `CORE` los archivos de la tabla; la app conserva `_20fps_Camera_iOSApp.swift` y `Assets.xcassets`. Correr las pruebas: siguen en verde.
- [ ] Agregar los dos targets al `project.xcproj`. `LockedCapture`: tipo ExtensionKit, `EXExtensionPointIdentifier = com.apple.securecapture`. `CameraControlWidget`: `com.apple.widgetkit-extension`. Ambos embebidos en la app, con identificador `Cybercomander.-20fps-Camera-iOS.<Nombre>`; textos de permiso de cámara, micrófono y Fotos también en `LockedCapture`. Validar con `xcodebuild -list` y `xcprojformatter`.
  El formato JSON del proyecto es nuevo y no encontré documentada su fase de incrustar extensiones. Si no valida, te pido crear los dos targets en Xcode (Archivo > Nuevo > Target) y sigo desde ahí.
- [ ] `OpenCameraIntent`: título "Abrir 120 FPS", `perform()` devuelve `.result()`. Control: `StaticControlConfiguration` con `ControlWidgetButton`, texto "120 FPS" y símbolo `video.fill`.
- [ ] `LockedCapture` mínima: vista previa y `onCameraCaptureEvent`. Sin ambas, iOS la cierra a los pocos segundos.
- [ ] En tu iPhone: abrir la app una vez, entrar a Ajustes > Cámara > Control de Cámara y elegir "120 FPS". Probar el botón **desbloqueado** (abre la app) y **bloqueado** (abre la extensión).
- [ ] Si no aparece: reinstalar, reiniciar y comparar el `Info.plist` generado con la plantilla de Xcode. Si aun así no aparece, me detengo y te lo digo antes de seguir con la Tarea 7.
- [ ] Commit `feat: abrir la app desde el botón Control de Cámara`.

### Tarea 2: Medir dual, foto y cine en tu iPhone (decide los valores)

Herramienta temporal, como `FormatProbe` en el commit `124467f`; se retira al terminar. Clips de 10 s.

- [ ] Medir trasera + frontal a 1080p60: `hardwareCost`, `systemPressureCost` y fotogramas perdidos, con estabilización `.cinematic` y `.standard`, y con lente 1× y .5. Repetir con dos `AVCapturePhotoOutput` conectadas.
- [ ] Elegir la primera combinación con ambos costos ≤ 1 y 0 perdidos: `.cinematic` → `.standard` → formatos con binning. Si ninguna sostiene 60 fps, me detengo y te muestro los números.
- [ ] Listar los formatos con `isCinematicVideoCaptureSupported`: lente, resolución, `videoFrameRateRangeForCinematicVideo`, zoom y apertura. Comprobar si acepta foto durante la grabación.
- [ ] Repetir la combinación ganadora 10 s dentro de `LockedCapture`, y CINE.
- [ ] Registrar resultados en `docs/iphone17-capacidades.md` y actualizar `iphone17-formats.json` con los campos nuevos de la Tarea 3.
- [ ] Commit `docs: medir captura dual y cine en el iPhone 17`.

### Tarea 3: Ajustes, modos y selección de formato

**Produce:**
- `enum CaptureMode: String, Codable, CaseIterable { case cine, video, photo }`
- `CameraConfiguration`: `mode = .video`, `dual = false`, `pipCorner = PiPCorner.topLeading`, `aperture: Float? = nil`
- `enum PiPCorner: String, Codable, CaseIterable { case topLeading, topTrailing, bottomLeading, bottomTrailing }`
- `FormatDescriptor`: `supportsMultiCam: Bool`, `cinematicMaxFPS: Double?`
- `FormatSelector.dualPair(for:in:) -> (back: FormatDescriptor, front: FormatDescriptor)?`

- [ ] Pruebas primero:
  - `oldSettingsSurviveTheUpdate`: un JSON sin los campos nuevos, con `fps: 60` y `codec: "hevc"`, decodifica con esos valores y `mode == .video`, `dual == false`. Requiere un `init(from:)` con `decodeIfPresent`.
  - `dualUses1080p60OnBothCameras`: con el archivo del iPhone 17, ambos son 1920 × 1080, `maxFPS >= 60`, `supportsMultiCam`, y 420v o 420f.
  - `dualKeepsTheUltraWideLens`: con `ultraWide = true`, la trasera es ultra gran angular.
  - `cineNeverExceedsItsFrameRate`: pedir CINE con 120 fps resuelve a un valor ≤ `cinematicMaxFPS` y trae aviso.
  - `aSingleCameraStillFinds1080p120`: no cambia el resultado actual.
- [ ] Implementar. `CameraModel.init` fuerza `mode = .video`, igual que hoy fuerza `ultraWide = false`.
- [ ] Commit `feat: modos de captura y formatos para dos cámaras`.

### Tarea 4: Motor de captura dual

**Produce:**
- `protocol CameraEngine: ClipRecorder` con `apply`, `start`, `stop`, `pause`, `resume`, `setZoom`, `setTorch`, `setExposureBias`, `focus(at:locked:)`; lo cumplen ambos motores. Los controles de dispositivo de `CaptureService` pasan a una extensión de `AVCaptureDevice` y se comparten.
- `struct PiPLayout { init(canvas: CGSize, corner: PiPCorner); var inset: CGRect; var cornerRadius: CGFloat }`
- `final class PiPCompositor { func render(back: CIImage, front: CIImage, layout: PiPLayout, into: CVPixelBuffer) }`
- `final class MovieWriter { init(url:video:audio:) throws; append(video:at:); append(audio:); pause(); resume(); finish() async throws -> URL }`
- `actor DualCaptureService: CameraEngine`, con `session: AVCaptureMultiCamSession` y `setCorner(_:)`

**Diseño**
- Cámara trasera como reloj maestro: cada fotograma suyo se compone con el último de la frontal. El desfase máximo es de un fotograma (16.7 ms).
- Entradas y salidas sin conexiones automáticas; conexiones explícitas. Mismo modo de estabilización en ambas, para que tengan el mismo retraso.
- Video y audio en una sola cola serial. `CVPixelBufferPool` para no asignar memoria por fotograma.
- La orientación se fija al empezar a grabar: 1080 × 1920 o 1920 × 1080. Core Image gira; no se cambia la conexión.
- `movieFragmentInterval` de 2 s y límite de 500 MB libres, como el motor actual. Mismos avisos en `RecordingEnd`.
- Interrupción, calor y segundo plano cierran el archivo igual que hoy.

- [ ] Pruebas de `PiPLayout`: el recuadro queda completo dentro del lienzo en las 4 esquinas, vertical y horizontal; ancho de 30 % del lado corto; margen de 4 %.
- [ ] Prueba de `PiPCompositor`: trasera roja y frontal verde → verde al centro del recuadro, rojo en la esquina opuesta, en ambas orientaciones.
- [ ] Pruebas de `MovieWriter` con fotogramas sintéticos a 60 fps: `writesEveryFrame` (120 fotogramas, 0 perdidos según `ClipValidator`), `pauseLeavesNoGap` (1 s + pausa de 3 s + 1 s = 2 s ± 1 fotograma), `finishingWithoutFramesThrows`.
- [ ] Implementar hasta que pasen.
- [ ] En el iPhone, `dualKeepsSixtyFrames`: 20 s con 3 fotos → 0 perdidos, ≥ 59.9 fps, 1 pista de video y 1 de audio.
- [ ] En el iPhone, `switchingEnginesReturnsTheCamera`: dual → una cámara → graba a 120 fps sin error.
- [ ] Commit `feat: grabar con la cámara frontal y trasera a la vez a 60 fps`.

### Tarea 5: Interfaz dual y fotos en dual

- [ ] `CameraModel.engine` elige el motor según `configuration.dual`: detiene uno antes de iniciar el otro. Escucha los eventos de ambos. El `recorder` inyectado en las pruebas se conserva.
- [ ] Pruebas: `dualIsIgnoredWhileRecording`, `turningDualOffRestoresTheFrameRate` (120 → dual a 60 → 120), `leavingVideoTurnsDualOff`.
- [ ] `DualPreview`: dos `AVCaptureVideoPreviewLayer` en la sesión dual. El recuadro usa `PiPLayout`, el mismo del archivo, se arrastra a una esquina y ofrece acciones de VoiceOver para moverlo.
- [ ] El botón de Captura dual deja de estar atenuado: amarillo cuando está activa. Se atenúan con motivo: HDR, Acción, otras resoluciones y fps, y cambiar de cámara ("Captura dual ya usa ambas cámaras.").
- [ ] Enfoque, zoom, flash y exposición actúan sobre la trasera. Zoom y exposición también desde el botón, si `supportsControls`.
- [ ] Foto en dual: ambas `AVCapturePhotoOutput` → `PiPCompositor` → una imagen. Botón visible también sin grabar. Si la Tarea 2 mostró pérdidas, se usa el fotograma ya compuesto (1080p) y el aviso lo dice.
- [ ] Prueba en el iPhone: vertical, horizontal, mover el recuadro grabando, pausar, llamada entrante.
- [ ] Commit `feat: interfaz de captura dual con recuadro móvil y fotos`.

### Tarea 6: Modos FOTO y CINE

- [ ] Las pestañas cambian `configuration.mode`; se quita el aviso "Esta versión solo tiene el modo Video.".
- [ ] **FOTO:** `sessionPreset = .photo`, sin salida de video, prioridad `.quality` y la mayor dimensión que admita el formato hasta 24 MP. Vista previa 4:3, disparador blanco, flash automático/sí/no con `AVCapturePhotoSettings.flashMode`. El botón físico toma foto. Con sonido de obturador; se silencia solo al grabar.
- [ ] Pruebas: `shutterTakesAPhotoInPhotoMode` (no llama a `record`), `photoModeDoesNotRecord`.
- [ ] **CINE:** formato medido en la Tarea 2, `isCinematicVideoCaptureEnabled` dentro de `beginConfiguration`, salida de metadatos con `requiredMetadataObjectTypesForCinematicVideoCapture` y la mejor estabilización que admita. Apertura en un panel, solo antes de grabar. Zoom dentro del rango del formato.
- [ ] Enfoque en CINE: tocar → `setCinematicVideoTrackingFocus(at:focusMode: .weak)`; mantener → `.strong`. Nunca toca `focusMode`, tampoco al aplicar ajustes ni con `subjectChanged`.
- [ ] Prueba en el iPhone, `cineRecordsAndFocuses`: enfocar, cambiar de escena y grabar 10 s sin excepción ni pérdidas al fps elegido.
- [ ] A mano: Fotos reconoce el clip como cinemático y permite editar el enfoque. Una foto y un video de 120 fps salen bien después de cambiar por los tres modos.
- [ ] Commits `feat: modo FOTO` y `feat: modo CINE con desenfoque y enfoque por toque`.

### Tarea 7: Cámara completa con el iPhone bloqueado

- [ ] `LockedCapture` muestra `CameraView`. Con `CAPTURE_EXTENSION` se excluyen `beginBackgroundTask`, `isIdleTimerDisabled` (pasa al archivo de la app) y "Abrir Ajustes". Se inyecta `scenePhase = .active`.
- [ ] Ajustes: `OpenCameraIntent.AppContext = CameraConfiguration`. La app lo actualiza al guardar; la extensión lo lee al abrir. Prueba: codificado ocupa menos de 4 KB.
- [ ] `ClipStore` de la extensión guarda en `sessionContentURL` y de ahí a Fotos. Al abrir, la app mueve lo que quede en `LockedCameraCaptureManager.shared.sessionContentURLs` a su carpeta de pendientes, reintenta y solo entonces llama a `invalidateSessionContent(at:)`.
- [ ] Pruebas: `lockedClipsBecomePending` y `aFailedMoveKeepsTheSession` (si no se pudo mover, no se invalida).
- [ ] Lo que la Tarea 2 mostró que no funciona bloqueado se atenúa y abre la app con `openApplication(for:)`; la app entra en ese modo. La miniatura también abre la app.
- [ ] En el iPhone, bloqueado: grabar en cada modo, tomar foto, bloquear a mitad de una grabación y confirmar que el clip aparece al abrir la app.
- [ ] Commit `feat: cámara completa desde la pantalla bloqueada`.

### Tarea 8: Aceptación

- [ ] Suite completa en simulador e iPhone, al mismo tiempo.
- [ ] Dual de 60 s: 0 perdidos y sincronía de audio, con `scripts/verify-clip.sh clip.mov 60`.
- [ ] Dual de 5 min para medir temperatura. Es larga a propósito: el calor no se puede medir en un minuto.
- [ ] Comparar pantallas en el simulador y revisar etiquetas de VoiceOver.
- [ ] Actualizar `README.md` y `docs/iphone17-capacidades.md`. Commit `docs: captura dual, foto, cine y Control de Cámara`.

## Verificación final

1. Ajustes > Cámara > Control de Cámara muestra "120 FPS" y el botón la abre, bloqueado y desbloqueado.
2. Un clip dual en Fotos: un solo video, 1080p, 60 fps, 0 perdidos, estabilizado y con audio.
3. Fotos desde FOTO, desde dual y durante una grabación.
4. Un clip de CINE se puede reenfocar en Fotos.
5. El modo Video sigue en 120 fps con 0 perdidos.

**De ti necesito:** iPhone desbloqueado y cerca, elegir la app en Ajustes, usar el botón físico y mirar las pruebas con el teléfono bloqueado.

**Ejecución recomendada:** en esta misma sesión, tarea por tarea, con una revisión final independiente. Las tareas dependen mucho entre sí y todas usan el mismo iPhone.

## Fuera de alcance

Cine en dual, dual en 4K, HDR o audio espacial, intercambiar cámara principal y recuadro, Live Photos, RAW y modo noche.
