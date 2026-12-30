# Funciones de cámara del iPhone 17 en FOTO, VIDEO y CINE: diseño y plan

> **Para quien lo ejecute:** usar `superpowers:executing-plans` tarea por tarea. Los pasos `- [ ]` sirven para dar seguimiento.

**Objetivo:** que CINE, VIDEO y FOTO tengan los ajustes de la app Cámara del iPhone 17 que Apple permite usar a otras apps, sin agregar modos a la barra.

**Arquitectura:** se conserva `CameraView` → `CameraModel` → motor activo (`CaptureService` o `DualCaptureService`). Los ajustes nuevos viven en `CameraConfiguration`; las reglas entre ellos son funciones puras; el motor consulta el soporte antes de asignar.

**Tecnología:** Swift, SwiftUI, AVFoundation, Core Image, Photos, Core Motion, Core Location. Sin dependencias externas.

## Contexto

La app ya graba a 120 fps, en 4K60, HDR, Acción, CINE y Captura dual, pero FOTO solo dispara y a VIDEO le faltan opciones. Se compararon las especificaciones y la guía de Apple (iOS 27) con el SDK 27.3 instalado y con lo medido en tu iPhone 17.

### Tus decisiones

- Los tres modos no cambian. Retrato, relación de aspecto y demás son ajustes **dentro** de ellos.
- Cámara lenta, time-lapse y video espacial son un ajuste de VIDEO llamado **TIPO**.
- Las funciones exclusivas del Pro quedan fuera por ahora.
- Solo funciones con API pública, sin imitaciones.

### Dónde queda cada función

| Modo | Controles del panel ⠿ |
|---|---|
| **FOTO** | Flash\*, Exposición\*, **Retrato**, **Apertura** (con Retrato), **Live**, **Relación** (4:3, 16:9, 1:1), **Temporizador** (3, 5, 10 s), **Resolución** (12, 24, 48 MP), **Macro**, **Encuadre** (cámara frontal), **Ajustes** |
| **VIDEO** | Flash\*, Exposición\*, Acción\*, Captura dual\*, Formato\*, **Tipo** (Normal, Lenta, Time-lapse, Espacial), **Ajustes** |
| **CINE** | Flash\*, Exposición\*, Formato\*, Apertura\*, **Ajustes** |

\* Ya existe.

**Ajustes** es una hoja con secciones:

- **Foto:** formato HEIF o JPEG, corrección de lente, disparo rápido, ubicación, leer códigos QR.
- **Video:** sonido espacial, estéreo o mono; reducción de viento; zoom de audio; estabilización mejorada; bloquear balance de blancos; fps automáticos con poca luz.
- **General:** cuadrícula, nivel, cámara frontal en espejo, aviso de lente sucio.

Gestos: mantener presionado el obturador en FOTO toma una **ráfaga**; doble toque **sigue el enfoque** de un sujeto; en CINE se ven los **recuadros de sujetos**.

### Lo que no se integra

| Función | Motivo |
|---|---|
| Teleobjetivo 4×/8×, 4K120, ProRAW, ProRes, ProRes RAW, Log 2, Genlock | Solo Pro. Lo decidiste así. |
| Modo noche manual, panorámica, Estilos Fotográficos, luces de retrato | No encontré API pública. Con poca luz, iOS ya procesa la foto al pedir máxima calidad. |
| Foto espacial | No hay captura directa: habría que armar el par estéreo a mano. El **video** espacial sí tiene API. |
| Ver fuera del encuadre | Exige dos cámaras encendidas en FOTO. |
| Video al mantener presionado en FOTO (QuickTake) | El gesto se usa para la ráfaga y VIDEO está a un toque. |
| Ráfaga agrupada en Fotos | Sin API pública: las fotos se guardan sueltas. |
| Bloquear cámara al grabar | Ya ocurre siempre: la app no cambia de lente al grabar. |

### Decisiones mías (corrígelas si no te gustan)

- La app abre en VIDEO, tipo Normal y sin Retrato. Los demás ajustes se recuerdan.
- Dos ajustes incompatibles nunca quedan activos juntos: **gana el último que tocas** y un aviso dice cuál se apagó.
- Los fps automáticos empiezan apagados, para no bajar cuadros sin que lo pidas.
- El time-lapse usa velocidad fija (15×, 30×, 60×, 120×), no la variable de Apple, y se guarda a 30 fps sin sonido.
- Ubicación empieza apagada; el permiso se pide al encenderla.

### Enfoques considerados

| Enfoque | Resultado |
|---|---|
| Ampliar `CaptureService` y separar solo lo que graba distinto (time-lapse) | **Elegido.** Conserva los 120 fps verificados y casi no agrega estructura. |
| Un motor por función | Descartado: duplica sesión, enfoque, zoom y controles, y cada cambio apaga la vista previa. |
| Reescribir con un motor único para todo | Descartado: pone en riesgo lo ya medido. |

## Restricciones globales

- Rama `feat/ajustes-camara`, creada desde `main` (`316afbb`), que ya contiene todo lo de `feat/captura-dual`. Sin worktree. Sin push ni PR hasta que lo pidas.
- Conventional Commits en español, **sin coautoría ni mención a Claude**.
- Comentarios declarativos, sin `<summary>`, que nombren el patrón o algoritmo.
- Textos en español de México. Solo API públicas. iOS 27.3.
- Consultar el soporte antes de asignar cualquier propiedad de AVFoundation: sus excepciones cierran la app.
- Una captura no se borra hasta que Fotos confirme que la guardó.
- Lo no disponible se ve atenuado y explica por qué. Todo control lleva nombre visible y etiqueta de accesibilidad.
- El video de 120 fps no cambia: `photosDoNotDropFrames` y `oneMinuteKeepsEveryFrame` siguen pasando.

## Puntos de revisión

| Situación | Qué debe pasar | Tarea |
|---|---|---|
| Falla el guardado de una foto Live | Foto y video quedan juntos en pendientes; el video no aparece como clip suelto | 3 |
| Cambias de modo o sales de la app durante el temporizador | La cuenta se cancela y no se toma la foto | 7 |
| Actualizas la app con ajustes guardados | Se conservan; los nuevos toman su valor inicial | 2 |
| Calor extremo o poco espacio en un time-lapse largo | Se detiene y guarda lo grabado | 10 |
| Combinas 48 MP con Live o Retrato | Gana el último, con aviso; la app no se cierra | 2 |

## Archivos

`CORE` = `120fps-Camera-iOS/CameraCore`, `TESTS` = `120fps-Camera-iOS/120fps-Camera-iOSTests`.

| Archivo | Responsabilidad |
|---|---|
| `CaptureIntent/CameraConfiguration.swift` | Modificar: ajustes nuevos y `effective` |
| `CORE/Models/PhotoRules.swift` | Crear: incompatibilidades entre ajustes de FOTO |
| `CORE/Models/PhotoCapture.swift` | Crear: foto, video Live y versión con desenfoque |
| `CORE/Models/TimelapseClock.swift` | Crear: qué fotogramas se conservan |
| `CORE/Services/PhotoProcessor.swift` | Crear: recorte y desenfoque con Core Image |
| `CORE/Services/TimelapseRecorder.swift` | Crear: time-lapse sobre `MovieWriter` |
| `CORE/Views/SettingsSheet.swift`, `CORE/Views/CompositionOverlay.swift` | Crear: hoja de ajustes; cuadrícula, nivel, cuenta regresiva y recuadros |
| `CaptureService`, `CameraEngine`, `DualCaptureService`, `PhotoDelegate`, `RecordingDelegate`, `ClipStore`, `CaptureEvent`, `Horizon`, `FormatDescriptor`, `FormatSelector`, `ZoomPlan`, `CameraModel`, `CameraView`, `CameraPreview`, `ControlsPanel`, `ClipReviewView`, `CameraTheme` | Modificar |

## Pruebas

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
P="-project 120fps-Camera-iOS/120fps-Camera-iOS.xcodeproj -scheme 120fps-Camera-iOS -only-testing:120fps-Camera-iOSTests"
xcodebuild test ${=P} -destination "platform=iOS Simulator,name=iPhone 17,OS=27.3" -derivedDataPath "$TMPDIR/dd-sim"
xcodebuild test ${=P} -destination "id=00008150-000A23141A04401C" -derivedDataPath "$TMPDIR/dd-iphone" -allowProvisioningUpdates
```

El segundo usa tu iPhone 17: conectado, desbloqueado y sin tocarlo. **Cada tarea** escribe primero la prueba, la ve fallar, implementa, pasa ambos comandos y cierra con un commit. Las pruebas con cámara van en `RealCameraTests` (`.serialized`).

---

### Tarea 0: rama y documentos

- [ ] Confirmar que el árbol está limpio, `git switch main` y `git switch -c feat/ajustes-camara`.
- [ ] Copiar este archivo a `docs/superpowers/plans/2026-12-29-ajustes-camara.md`. Commit: `docs: plan de ajustes de cámara del iPhone 17`.

### Tarea 1: medir lo que admite tu iPhone 17

Todo lo posterior depende de esto. Es una prueba temporal, `CapabilityProbe`, que se borra al terminar.

**Produce:** en `FormatDescriptor`, campos opcionales para que el JSON anterior siga siendo válido: `supportsSpatial: Bool?`, `supportsAutoFPS: Bool?`, `supportsFocusTracking: Bool?`, `supportsSmartFraming: Bool?`.

- [ ] Con `sessionPreset = .photo` y calidad `.quality`, imprimir por cámara (trasera dual virtual, gran angular, ultra gran angular; frontal gran angular, ultra gran angular y TrueDepth): `supportedMaxPhotoDimensions` **después** de confirmar la configuración, Live, profundidad y sus rangos de zoom, corrección de lente, captura rápida, relaciones de aspecto dinámicas y detección de suciedad.
- [ ] Tomar una foto real de 12, 24 y 48 MP con cada cámara trasera y medir su tamaño y tiempo.
- [ ] Grabar 5 s: 1080p240 trasera con H.264 y HEVC, con y sin estabilización; espacial 1080p30; 1080p120 con `AVCaptureMetadataOutput` conectada. Verificar con `scripts/verify-clip.sh`.
- [ ] Guardar en Fotos un retrato con tres recursos (`.photo` original con profundidad, `.fullSizePhoto` con desenfoque y `.adjustmentData`). Revisar en el iPhone que se vea desenfocado y ofrezca Revertir.
- [ ] Regenerar `TESTS/Fixtures/iphone17-formats.json` y anotar los resultados en `docs/iphone17-capacidades.md`.
- [ ] Aplicar esta tabla:

| Si la medición dice… | Entonces |
|---|---|
| La cámara dual virtual no da 24 o 48 MP | Esos tamaños usan el lente individual, como hoy; 12 MP usa la dual |
| Un tamaño no existe en una cámara | Se ve atenuado en ella |
| Fotos no acepta los tres recursos | Se guarda solo la versión con desenfoque |
| 240 fps pierde fotogramas con estabilización | LENTA se graba sin ella |
| La salida de metadatos quita fotogramas a 120 fps | El seguimiento de enfoque se limita a FOTO y a VIDEO hasta 60 fps |

- [ ] Commit: `docs: medir foto, cámara lenta y video espacial en el iPhone 17`.

### Tarea 2: ajustes, reglas y panel por modo

**Produce**, en `CameraConfiguration`:

```swift
enum VideoKind: String { case normal, slow, timelapse, spatial }
enum PhotoAspect: String { case fourThree, sixteenNine, square }   // "4:3", "16:9", "1:1"
enum PhotoSize: Int { case mp12 = 12, mp24 = 24, mp48 = 48 }
enum FrontFraming: String { case auto, portrait, landscape }
enum AudioMode: String { case spatial, stereo, mono }
var kind = VideoKind.normal, slowFPS = 240, timelapseSpeed = 15
var portrait = false, portraitAperture: Float = 4.5, live = false, aspect = PhotoAspect.fourThree
var timer = 0, photoSize = PhotoSize.mp12, macro = true, framing = FrontFraming.portrait
var jpeg = false, lensCorrection = true, fastShooting = true, location = false, scansQR = true
var audio = AudioMode.spatial, windReduction = true, audioZoom = true
var enhancedStabilization = false, lockWhiteBalance = false, autoFPS = false
var grid = false, level = false, mirrorFront = true, smudgeHints = true
```

`isDual` exige además `kind == .normal`. También:

- `PhotoRules.resolve(_ requested: CameraConfiguration, from previous: CameraConfiguration) -> (configuration: CameraConfiguration, notice: String?)`
- `CameraControl.controls(for mode: CaptureMode, isFront: Bool, isPortrait: Bool) -> [CameraControl]`

Reglas: Retrato apaga Live y pasa a 12 MP; 48 MP apaga Live y Retrato; 16:9 y 1:1 apagan Live; Live apaga Retrato, vuelve a 4:3 y baja 48 a 12 MP.

- [ ] Pruebas en `TESTS/PhotoRulesTests.swift`:

```swift
@Test func lastChoiceWins() {
    var before = CameraConfiguration(mode: .photo); before.live = true
    var wanted = before; wanted.photoSize = .mp48
    let result = PhotoRules.resolve(wanted, from: before)
    #expect(result.configuration.photoSize == .mp48 && !result.configuration.live)
    #expect(result.notice == "Live se apagó: no admite 48 MP.")
}
```

Más un caso por cada regla. En `FormatSelectorTests`: ajustes viejos sin los campos nuevos toman el valor inicial. `sharedSettingsFitInTheAppContext` debe seguir bajo 4 KB.

- [ ] Implementar campos, `init(from:)` y reglas. `CameraModel.update` llama a `PhotoRules` en FOTO. Al abrir: `kind = .normal`, `portrait = false`.
- [ ] `ControlsPanel` muestra solo los controles del modo y se desplaza en vertical. El gesto de cerrar pasa a la barrita superior para no chocar con el desplazamiento. La barra superior filtra con la misma función y conserva el orden guardado.
- [ ] Crear `SettingsSheet` y el control `settings` ("AJUSTES", ícono `gearshape`). Cada tarea agrega sus filas al integrar la función: **ninguna fila aparece antes de funcionar**.
- [ ] Commit: `feat: ajustes por modo y reglas entre opciones de foto`.

### Tarea 3: guardar fotos con acompañantes

**Produce:** `struct PhotoCapture: Sendable { var data: Data; var isJPEG = false; var livePhoto: URL?; var rendered: Data? }`. `ClipRecorder.takePhoto()` devuelve `PhotoCapture`; `ClipStore.savePhoto(_ capture: PhotoCapture, location: CLLocation?)`.

Consumidores que cambian: `CaptureService`, `DualCaptureService`, `FakeRecorder`, `CameraModel.takePhoto` y las pruebas reales que usan `takePhoto()`.

En pendientes comparten nombre: `<id>.heic` o `.jpg`, `<id>.live` y `<id>.rendered`. La extensión `.live` evita que el video Live se confunda con un clip `.mov`; al guardarlo se declara `UTType.quickTimeMovie`.

- [ ] Pruebas en `CameraLogicTests`: `aFailedLivePhotoKeepsBothFiles` (`pending()` devuelve 1 elemento y ambos archivos existen), `aSavedLivePhotoRemovesBothFiles`, `lockedLivePhotosKeepTheirPair` (`adopt` conserva el nombre común), `jpegStaysPending`, `discardRemovesCompanions`.
- [ ] Implementar. `adopt` mueve primero los acompañantes y libera la carpeta solo si todo se movió.
- [ ] Commit: `feat: guardar fotos con su video Live y su versión con desenfoque`.

### Tarea 4: resolución, macro, zoom y formato

- [ ] Pruebas de `ZoomPlan` en FOTO trasera: rango `0.5...10`, `display 1` → `factor 2`, `ultraWide == false`; con lente individual, el comportamiento actual.
- [ ] `configurePhoto` usa `.builtInDualWideCamera` atrás según la tabla de la Tarea 1. Macro encendida: cambio de lente `.auto`; apagada: `.restricted` con la condición `.videoZoomChanged`.
- [ ] `maxPhotoDimensions` toma el tamaño mayor que no exceda el elegido y se asigna **antes** de `commitConfiguration`. 24 MP exige calidad `.quality`; 48 MP, `.balanced` o `.quality`.
- [ ] Activar si hay soporte: corrección de lente, reducción de ojos rojos con flash, captura sin retraso y captura rápida. Filas HEIF/JPEG, Corrección de lente y Disparo rápido en `SettingsSheet`.
- [ ] Panel RESOLUCIÓN (12, 24, 48) y botón MACRO. Un tamaño no disponible explica: "48 MP no está disponible con esta cámara."
- [ ] Prueba real `photoSizesMatchTheChoice`: cada tamaño disponible entrega sus megapixeles con ±5 %.
- [ ] Commit: `feat: fotos de 24 y 48 MP, macro y zoom continuo`.

### Tarea 5: Live y relación de aspecto

**Produce:** `PhotoProcessor.crop(_ data: Data, to aspect: PhotoAspect) throws -> Data` y `PhotoAspect.crop(in size: CGSize) -> CGRect`: centrado, en la orientación de la imagen, con lados pares.

- [ ] Pruebas: 3024×4032 en 1:1 → 3024×3024; en 16:9 → 2268×4032; horizontal 4032×3024 en 16:9 → 4032×2268. El recorte conserva EXIF, orientación y mapa de ganancia HDR cuando la foto lo trae.
- [ ] Live: agregar micrófono en FOTO solo con Live encendido, `isLivePhotoCaptureEnabled`, y `livePhotoMovieFileURL` por toma. `PhotoDelegate` responde a `didFinishProcessingLivePhotoToMovieFileAt` y entrega todo en `didFinishCaptureFor`. Si falla solo el video, se guarda la foto con el aviso "Se guardó la foto sin Live."
- [ ] La vista previa toma la proporción elegida, animada: 402×536, 402×715 o 402×402.
- [ ] Prueba real `livePhotoHasItsMovie`: el video existe y dura entre 1 y 4 s.
- [ ] Commit: `feat: Live Photos y relación de aspecto en FOTO`.

### Tarea 6: Retrato dentro de FOTO

- [ ] Cámara trasera dual virtual con zoom 1× y 2×, dentro de `supportedVideoZoomRangesForDepthDataDelivery`; adelante, TrueDepth. Entregar e incrustar profundidad y máscara de retrato si hay soporte.
- [ ] `PhotoProcessor.portrait(_ data: Data, aperture: Float) throws -> Data` con `CIContext.depthBlurEffectFilter(forImageData:)` e `inputAperture`. Se guarda según la Tarea 1. Si no hay profundidad, se guarda la foto normal: "Se guardó sin desenfoque: acércate o busca más luz."
- [ ] El panel APERTURA existente ajusta `portraitAperture` en FOTO (mismos valores f/2 a f/16). La vista previa **no** muestra el desenfoque: el panel dice "El desenfoque se aplica al guardar."
- [ ] Con relación distinta de 4:3, desenfocar primero y recortar después ambas versiones.
- [ ] Prueba real `portraitHasDepth` con ambas cámaras: la foto trae profundidad y la versión desenfocada es distinta.
- [ ] Commit: `feat: retrato con profundidad y apertura en FOTO`.

### Tarea 7: temporizador y ráfaga

**Produce** en `CameraModel`: `private(set) var countdown: Int?`, `startBurst()`, `endBurst()`, `private(set) var burstCount: Int`.

- [ ] Pruebas con `FakeRecorder` (el reloj se inyecta para no esperar): el temporizador de 3 s toma una sola foto; otro toque lo cancela; cambiar de modo, de cámara o salir de la app lo cancela; `endBurst` deja de disparar y todas las fotos quedan guardadas o pendientes.
- [ ] El obturador distingue toque y presión de 0.3 s. Al mantener, toma una foto tras otra a 12 MP, con prioridad `.speed` y sin flash, Live ni Retrato, hasta soltar o llegar a 100. Cada foto se escribe en pendientes al llegar y se envía a Fotos al terminar, para no acumular memoria.
- [ ] Mostrar la cuenta regresiva grande y el contador de la ráfaga, con anuncio de VoiceOver.
- [ ] Prueba real `burstKeepsEveryPhoto`: 3 s de ráfaga sin errores; anotar fotos por segundo en el documento.
- [ ] Commit: `feat: temporizador y ráfaga en FOTO`.

### Tarea 8: encuadre de la cámara frontal

- [ ] En FOTO frontal sin Retrato, usar `.builtInUltraWideCamera` frontal con un formato que declare `supportedDynamicAspectRatios`.
- [ ] VERTICAL y HORIZONTAL llaman a `setDynamicAspectRatio(_:completionHandler:)` solo con valores declarados. AUTO usa `smartFramingMonitor`: `enabledFramings = supportedFramings` antes de arrancar, observar `recommendedFraming` y aplicar proporción y zoom. Detener el monitor al salir de FOTO o de la cámara frontal.
- [ ] La vista previa sigue la proporción activa. La selfie horizontal se toma con el iPhone en vertical.
- [ ] Prueba real `frontFramingChangesTheShape`: VERTICAL entrega alto > ancho y HORIZONTAL ancho > alto.
- [ ] Commit: `feat: encuadre automático, vertical y horizontal en la cámara frontal`.

### Tarea 9: cámara lenta y video espacial

`effective` por tipo:

| Tipo | Ajustes |
|---|---|
| `slow` | 1080p, `slowFPS` (240 o 120; frontal siempre 120), sin HDR ni Acción |
| `spatial` | 1080p30, HEVC, trasera dual virtual, zoom fijo, sin Acción |

- [ ] Pruebas con el JSON medido: LENTA elige 1080p240 atrás y 120 al frente; ESPACIAL elige un formato con `supportsSpatial`; volver a NORMAL recupera los fps anteriores; activar Dual vuelve a NORMAL y viceversa.
- [ ] `RecordingMetadata.items(fps: Int, isSlow: Bool)`: LENTA **no** lleva la marca de velocidad normal, y así Fotos la reproduce lenta (medido). En la revisión de la app, `player.defaultRate = 30 / fps`.
- [ ] Espacial: asignar duración de fotograma y estabilización `.cinematic`, luego `isSpatialVideoCaptureEnabled` si `isSpatialVideoCaptureSupported`. Después **no** se tocan zoom ni duración: lanzan excepción o se sobrescriben. Observar `spatialCaptureDiscomfortReasons`: "Hay poca luz para video espacial." y "Aléjate del sujeto."
- [ ] Espacial se graba en horizontal. En vertical, el botón rojo avisa "Gira el iPhone en horizontal." y no graba.
- [ ] Panel TIPO con las cuatro opciones y sus valores. FORMATO queda atenuado en LENTA y ESPACIAL, con el motivo.
- [ ] Pruebas reales: `slowMotionKeepsEveryFrame` (> 239 fps, 0 perdidos) y `spatialVideoHasTwoViews` (pista con la característica `.containsStereoMultiviewVideo`).
- [ ] Commit: `feat: cámara lenta a 240 fps y video espacial en VIDEO`.

### Tarea 10: time-lapse

**Produce:** `struct TimelapseClock { let speed: Int; mutating func position(of time: CMTime) -> CMTime?; mutating func pause(at: CMTime); mutating func resume(at: CMTime) }`. Conserva un fotograma cada `speed / 30` segundos y devuelve su lugar a 30 fps. `TimelapseRecorder` escribe con el `MovieWriter` existente, sin audio.

- [ ] Pruebas del reloj: a 15×, 30 s de cámara a 30 fps dan 60 fotogramas (2 s de video); una pausa no deja hueco; marcas repetidas o atrasadas se ignoran.
- [ ] En TIME-LAPSE, `CaptureService` conecta `AVCaptureVideoDataOutput` en lugar de `movieOutput` (HD o 4K a 30 fps) y delega grabar, pausar, terminar y contar segundos. Al volver, restaura `movieOutput`.
- [ ] Terminar y guardar si se interrumpe la sesión, falta espacio (reutilizar `hasSpace` de `DualCaptureService`) o el calor es crítico. Prueba: una interrupción entrega un archivo válido con su aviso.
- [ ] El contador muestra el tiempo real transcurrido. TIPO agrega la fila VELOCIDAD con ejemplo: "15×: 1 minuto dura 4 s."
- [ ] Prueba real: 20 s a 15× dan 1.3 s de video ±1 fotograma y, después, 1080p120 sigue en 119.9 fps.
- [ ] Commit: `feat: time-lapse en VIDEO`.

### Tarea 11: sonido, imagen y enfoque en VIDEO y CINE

- [ ] Sonido: espacial → `.firstOrderAmbisonics`, estéreo → `.stereo`, mono → `.none`. Viento y zoom de audio solo si el modo no es `.none` y hay soporte. Dual conserva su estéreo.
- [ ] Estabilización mejorada: `.cinematic` en vez de `.standard` (a 120 fps ya se midió sin pérdidas). Con Acción se ve atenuada: manda Acción.
- [ ] Bloquear balance de blancos al empezar a grabar y devolverlo a automático al terminar, también si hay error.
- [ ] Fps automáticos: solo si el formato los admite. Se asignan **después** de las duraciones, que no se vuelven a tocar. A 120 fps se ven atenuados.
- [ ] Seguimiento de enfoque: doble toque activa `isContinuousAutoFocusTrackingEnabled` con salida de metadatos `.focusTrackedObject`; un toque simple lo quita. `CameraPreview` hace que el toque simple espere al doble. Nunca en CINE, donde lanza excepción.
- [ ] CINE: recuadros amarillo (enfocado) y gris (detectado) desde la salida de metadatos que ya existe; tocar uno cambia el sujeto. Mantener presionado usa `setCinematicVideoFixedFocus`, que fija la distancia, en lugar del seguimiento `.strong`.
- [ ] Pruebas: cada `AudioMode` da el número de canales esperado; el balance vuelve a automático tras grabar; `cineRecordsAndFocuses` y `oneMinuteKeepsEveryFrame` siguen en verde.
- [ ] Commit: `feat: sonido, estabilización y seguimiento de enfoque`.

### Tarea 12: ayudas y ajustes generales

- [ ] Cuadrícula de tercios y nivel. `Horizon` publica también `roll: Double` solo con el nivel encendido; la línea se pone amarilla a menos de 1°.
- [ ] Espejo: `orient` recibe `mirrorFront`. Dual usa el mismo valor en vista previa y archivo. `frontIsSavedAsSeenOnScreen` cubre ambos casos.
- [ ] Lente sucio: detección cada 60 s dentro de la configuración, solo si el formato la admite y no se graba. Aviso: "Limpia el lente de la cámara."
- [ ] Códigos QR en FOTO: un botón muestra el **dominio** y abre el enlace solo al tocarlo; únicamente `http` y `https`. Oculto con el iPhone bloqueado. Prueba: `tel:`, `javascript:` y texto suelto no ofrecen abrir.
- [ ] Ubicación: `NSLocationWhenInUseUsageDescription` = "La ubicación se agrega a tus fotos y videos." Se asigna a `PHAssetCreationRequest.location` en fotos y videos. Sin permiso, el interruptor regresa a apagado y lo explica. Se oculta en la extensión.
- [ ] Commit: `feat: cuadrícula, nivel, códigos QR, ubicación y aviso de lente sucio`.

### Tarea 13: cierre

- [ ] Ambos comandos de prueba completos en verde.
- [ ] Revisar en el simulador los tres modos, el panel desplazado, AJUSTES y texto grande, con capturas.
- [ ] Recorrido manual en tu iPhone (lista abajo), también desde la pantalla bloqueada. Lo que no funcione ahí se atenúa y ofrece abrir la app.
- [ ] Confirmar que `CapabilityProbe` ya no existe. Actualizar README (funciones, límites y lo no integrado) y `docs/iphone17-capacidades.md`.
- [ ] Revisión final del diff completo con `/code-review` y corregir lo confirmado. Commit: `docs: funciones de FOTO, VIDEO y CINE`.

## Verificación de punta a punta en el iPhone 17

1. **FOTO:** 12, 24 y 48 MP; 16:9 y 1:1; Live se anima en Fotos; Retrato se ve desenfocado; temporizador, ráfaga y macro a unos 3 cm; selfie horizontal con el iPhone en vertical.
2. **VIDEO:** LENTA se reproduce lenta en Fotos; NORMAL a 120 fps se ve a velocidad normal; TIME-LAPSE de 2 minutos; Fotos muestra ESPACIAL como espacial.
3. **CINE:** cambiar de sujeto tocando su recuadro y editar el enfoque después en Fotos.
4. **Resistencia:** negar el permiso de Fotos, tomar una Live, volver a permitirlo y reintentar; recibir una llamada durante un time-lapse.
5. `scripts/verify-clip.sh` sobre un clip de 120 fps grabado al final: `RESULTADO: OK`.

## Ejecución

Recomiendo hacerlo **en esta sesión, tarea por tarea**, con una revisión al final: casi todas modifican `CaptureService` y `CameraModel`, y las pruebas comparten un solo iPhone. La Tarea 1 va primero porque puede reducir lo que se ofrece en las demás.
