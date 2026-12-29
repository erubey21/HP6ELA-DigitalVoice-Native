# Preparación para iOS/iPadOS (no es un compromiso de entrega)

## Qué se reutiliza tal cual
- **Núcleos C:** `CDVProto` (M17), `CDVCodec` (Codec 2 y `dv_vocoder` sobre mbelib-neo) y `CDVDMR`. Son C11 sin dependencias del sistema. Codec 2 y mbelib-neo se compilarían para `arm64-apple-ios` desde los mismos commits fijados.
- **Swift sin AppKit:**
  - `DVBackend`, `DVLocalBackend` (`NWUDPTransport` usa Network.framework, disponible en iOS) y `DVVocoder`;
  - `DVDMR` (perfiles, opciones, calculadora, sesión) y `DVCredentials` (Keychain de iOS, mismo atributo `AfterFirstUnlockThisDeviceOnly`);
  - `DVDirectory` (URLSession) y `DVActivity` (SQLite del sistema).
- **Modelos de datos:** ajustes y perfiles en `Codable` con decodificación tolerante.

## Qué hay que adaptar
| Área | macOS (actual) | iOS |
|---|---|---|
| Audio | AVAudioEngine con selección de dispositivo por CoreAudio HAL | `AVAudioSession` (categoría `.playAndRecord`, modo `.voiceChat`, Bluetooth HFP/A2DP), interrupciones y cambios de ruta |
| Segundo plano | La app sigue en la barra de menús | Solo con el modo de fondo `audio` mientras se reproduce o graba de verdad. Sin audio, el sistema suspende la app y el enlace UDP cae; el keepalive no la mantiene viva. **No se promete RX permanente** |
| Inicio automático | SMAppService (opcional, desactivado) | **No existe** en iOS: no se ofrecerá |
| Barra de menús | `MenuBarExtra` | Actividad en vivo y Dynamic Island como estudio futuro, sin compromiso |
| Suspensión | `NSWorkspace.willSleep/didWake` | `scenePhase`. La TX se desarma al pasar a segundo plano |
| Permisos | `NSMicrophoneUsageDescription`, Hardened Runtime | Igual en Info.plist; red local si se usa un master de laboratorio en la LAN (`NSLocalNetworkUsageDescription`) |
| Portapapeles y archivos | `NSPasteboard`, `NSSavePanel` | `UIPasteboard`, `ShareLink`/`fileExporter` |
| Interfaz | Ventana con paneles laterales | `NavigationSplitView` en iPad y pila en iPhone, con las mismas vistas de datos |

## Licencias y distribución
Las restricciones son las mismas que en macOS: GPL-3.0-or-later por mbelib-neo, solo para uso personal experimental, y la revisión de patentes AMBE sigue pendiente. La App Store **no** es compatible con estos términos. Solo cabría una instalación personal firmada con la cuenta de desarrollador del operador.

## 0.5.0
`CDVYSF`, `CDVNXDN`, `DVYSF`, `DVNXDN`, `DVDirectory` (HostDirectoryStore y RadioIDStore) y los tipos de `DVBackend` no importan AppKit. Solo dependen de Foundation, Network (a través de `DVLocalBackend`) y C portable.

Las vistas y `ReflectorController` viven en la app (macOS). En iOS se reescribirían con SwiftUI de iOS sobre las mismas sesiones.
