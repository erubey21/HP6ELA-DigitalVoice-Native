# Arquitectura multiplataforma (macOS ARM64 → iOS/iPadOS)

Fecha: 2026-12-11. Versión de referencia: native-0.5.2. Complementa ARCHITECTURE.md (estado por módulo) e IOS-PORTING.md (adaptaciones ya identificadas).

> Este documento es planificación. No cambia código operativo. macOS sigue siendo la plataforma principal; iOS/iPadOS se estudia sin comprometer fechas.
>
> Principios fundamentales que esta arquitectura debe respetar (ROADMAP.md §0): app gratuita sin suscripción; voz procesada en el dispositivo; conexión directa a las redes; masters y reflectores personalizados; PTT directo y TOT configurable; código compartido entre macOS, iOS y iPadOS; DVSwitch propio solo como opción; monitorización simultánea de varios protocolos; D-STAR al final.
>
> Aplicaciones: **HP6ELA Digital Voice Native** es la aplicación de este documento. **HP6ELA Digital Voice Remote 0.4.0** es otra aplicación (modo remoto por SSH al DVSwitch del VPS) y no se modifica.

## 1. Capas

```
┌──────────────────────────────── Presentación (SwiftUI por plataforma) ────────────────────────────────┐
│ macOS: ventana + MenuBarExtra · iPadOS: NavigationSplitView · iOS: pila + Push to Talk del sistema    │
└──────────────────────────────────────────────┬────────────────────────────────────────────────────────┘
                                               │ estado observable (sin AppKit/UIKit)
┌──────────────────────────────── Aplicación (Swift, compartida) ───────────────────────────────────────┐
│ Controladores por protocolo · Memorias/zonas · Last Heard · Arbitraje de audio · Política de TX/TOT  │
└───────┬──────────────────┬──────────────────┬──────────────────┬──────────────────┬───────────────────┘
        │                  │                  │                  │                  │
┌───────▼──────┐ ┌─────────▼───────┐ ┌────────▼────────┐ ┌───────▼────────┐ ┌───────▼─────────────────┐
│ Transporte   │ │ Vocoders        │ │ Audio           │ │ Directorios    │ │ Persistencia y          │
│ DatagramTr., │ │ DVVocoderProvider│ │ AudioIO (puerto)│ │ HostDirectory, │ │ credenciales            │
│ NWUDP, IAX2, │ │ local / hardware│ │ macOS: HAL      │ │ RadioID, M17   │ │ SQLite, Codable,        │
│ remoto (TLS) │ │ / remoto        │ │ iOS: AVAudioSess│ │                │ │ Keychain                │
└───────┬──────┘ └─────────┬───────┘ └────────┬────────┘ └────────────────┘ └─────────────────────────┘
        │                  │                  │
┌───────▼──────────────────▼──────────────────▼─────────────────────────────────────────────────────────┐
│ Núcleos C11 portables (sin E/S, sin hilos, reloj inyectado): CDVProto (M17), CDVDMR, CDVYSF, CDVNXDN,│
│ futuros CDVP25, CDVDSTAR, CDVIAX; CDVCodec (dv_vocoder sobre mbelib-neo y Codec 2)                     │
└───────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

Reglas:
1. Los núcleos C no conocen la plataforma. Se prueban en Linux y macOS con ASan/UBSan y se compilan sin cambios para `arm64-apple-ios`.
2. Los módulos Swift compartidos solo importan Foundation, Network, AVFAudio (tipos) y Security. Ya cumplen esto `DVBackend`, `DVLocalBackend`, `DVVocoder`, `DVDMR`, `DVYSF`, `DVNXDN`, `DVDirectory`, `DVActivity` y `DVCredentials` (IOS-PORTING.md).
3. Todo lo que depende de la plataforma entra por un **puerto** (protocolo Swift) con una implementación por sistema: audio, segundo plano, entrada de PTT, presentación del sistema.
4. Un protocolo nuevo se añade como núcleo C + sesión Swift + vista, sin tocar los demás.

## 2. Módulos nuevos previstos

| Módulo | Capa | Contenido | Fase |
|---|---|---|---|
| `CDVP25` | C | LDU1/LDU2, IMBE con entrelazado P25, protocolo P25Gateway | F |
| `CDVYSF` (ampliación) | C | YSF VW (IMBE) y FCS | F/G |
| `CDVIAX` | C | IAX2 mínimo (RFC 5456) para nodos AllStarLink: registro, NEW/ACCEPT, VOICE μ-law/GSM según el nodo | G |
| `CDVDSTAR` | C | DPlus (REF), DExtra (XRF), DCS; cabecera, datos lentos, secuencias | I (última) |
| `DVMemories` | Swift | Memorias y zonas multiprotocolo (Codable + SQLite), recientes | H |
| `DVLastHeard` | Swift | Índice de llamadas sobre DVActivity, búsqueda, acciones (unirse, privada, responder) | H |
| `DVAudioArbiter` | Swift | Prioridad y mezcla entre sesiones RX simultáneas; TX exclusiva global | H |
| `DVPTTInput` | Swift (puerto) | Teclado, HID/Bluetooth, botón en pantalla, enclavamiento; iOS: Push to Talk del sistema | H / iOS-3 |
| `DVRemoteLink` | Swift | Enlace seguro con un DVSwitch propio (sustituye el túnel SSH de HP6ELA Digital Voice Remote 0.4.0 en el modo remoto) | J |
| `DVModem` | C + Swift | Protocolo serie MMDVM (investigación) | Futuro |

## 3. Vocoders modulares
Interfaz única (`DVVocoderProvider`), elegible por protocolo y visible en la interfaz como hace Unified Radios con sus códecs:

| Proveedor | Plataformas | Uso | Notas |
|---|---|---|---|
| `LocalMbeProvider` (mbelib-neo 2.6.15) | macOS, iOS | AMBE 2400, AMBE+2 2450, IMBE 4400 | Actual. Sujeto a LICENSING-AND-PATENTS.md |
| `LocalCodec2Provider` | macOS, iOS | M17 (3200/1600) | Actual |
| `DVSIHardwareProvider` | macOS (USB serie) | AMBE-3000 (ThumbDV, DVstick 30) | Opción con licencia de patente incluida en el chip. iOS: sin acceso USB serie general (DroidStar tampoco lo ofrece en iOS) |
| `RemoteVocoderProvider` | macOS, iOS | Transcodificación en un DVSwitch o servidor propio del operador | Equivalente autohospedado a «Home Codec». Nunca un servicio de HP6ELA |
| `NullProvider` | todas | Pruebas y controles negativos | — |

Criterios: la interfaz trabaja con tramas de 20 ms y contexto por flujo; el proveedor se elige por perfil; cambiar de proveedor no cambia el protocolo; la app muestra qué proveedor procesa cada flujo.

## 4. Modalidades de funcionamiento

| Modalidad | Qué ocurre | Requisitos | Estado |
|---|---|---|---|
| **Autónomo** | Conexión directa del dispositivo a redes y reflectores; vocoder local | Ninguno externo | DMR (Q), M17 (R), YSF DN (C), NXDN (C) |
| **Remoto** | La app es un terminal de audio de un DVSwitch propio (Analog_Bridge/MMDVM_Bridge) | Servidor del operador. Hoy lo cubre otra aplicación, HP6ELA Digital Voice Remote 0.4.0, por SSH; en el futuro, `DVRemoteLink` cifrado y autenticado | Remote 0.4.0 operativa, sin cambios |
| **Híbrido** | El perfil indica, por protocolo, si se procesa en local o en remoto | Selección explícita; sin conmutación silenciosa | `HybridCoordinator` (reglas); completo en fase J |

Reglas comunes: una sola TX a la vez en todo el sistema; sin puentes automáticos entre protocolos; el modo remoto nunca se activa sin que el operador lo elija.

## 5. Audio
| Aspecto | macOS | iOS/iPadOS |
|---|---|---|
| Captura y reproducción | AVAudioEngine; selección de dispositivo por CoreAudio HAL | AVAudioSession `.playAndRecord`, modo `.voiceChat`; rutas Bluetooth HFP; interrupciones y cambios de ruta |
| Con Push to Talk del sistema | — | El sistema activa y desactiva la sesión de audio (`channelManager(_:didActivate:)`); la app no debe activarla por su cuenta ni poner sonidos propios de micrófono |
| Procesado común | 8 kHz mono, limitador −1 dBFS, jitter buffer por flujo, ocultación de pérdidas | Igual (código compartido) |
| Pendiente | AGC opcional; prerrollo contra pérdida de las primeras palabras (medir primero) | Igual |

## 6. iOS/iPadOS: segundo plano y Push to Talk

### 6.1 Lo que exige Apple (documentación de Push to Talk, consultada 2026-12-11)
- Capacidades: modo de fondo Push to Talk, capacidad Push to Talk y Push Notifications; `NSMicrophoneUsageDescription`.
- Solo puede haber **un canal PTT activo en el sistema**; unirse exige que la app esté en primer plano con interacción del usuario.
- Al crear el `PTChannelManager` el sistema entrega un **token APNs efímero**, válido mientras dure el canal.
- **Recepción en segundo plano:** el servidor de la app envía una notificación APNs con `apns-push-type: pushtotalk`, tema `<bundle id>.voip-ptt`, prioridad 10 y caducidad 0. El sistema despierta la app, que devuelve `PTPushResult.activeRemoteParticipant` y reproduce el audio cuando se activa la sesión.
- **TX:** desde la interfaz del sistema, desde la app en primer plano o desde un accesorio Bluetooth; los botones de reproducir/pausa de auriculares con cable y CarPlay generan inicio y fin de TX.
- **Redes sin APNs:** *Local Push Connectivity* (extensión App Push Provider) puede sustituir a APNs en redes Wi-Fi configuradas.
- El servicio Push Notifications **no está disponible para equipos personales gratuitos**; exige el programa de desarrollador de pago.

### 6.2 Consecuencia para un proyecto sin servidores de HP6ELA
Las redes de radioaficionado (reflectores, masters DMR) no envían notificaciones APNs. Para despertar la app con una llamada entrante hace falta un componente que:
1. escuche el TG o reflector en nombre del usuario;
2. envíe la notificación `pushtotalk` firmada con la clave APNs del **equipo de desarrollador que firmó la app**.

Diseño autohospedado propuesto (**HP6ELA Wake Relay**, opcional):
- Servicio pequeño en el VPS o DVSwitch **del propio operador**, con su propia clave APNs (cada instalación firmada por su propio equipo de desarrollador).
- Solo envía avisos (quién habla, TG); el audio lo obtiene la app al despertar, directamente de la red o del DVSwitch.
- Alternativa sin APNs en casa: Local Push Connectivity sobre la Wi-Fi propia.
- Sin relé: la app recibe solo en primer plano o mientras reproduce audio (modo de fondo `audio`), sin promesa de RX permanente.

### 6.3 Otras restricciones
| Tema | Impacto | Decisión propuesta |
|---|---|---|
| Wi-Fi ↔ celular | Cambio de IP: el master/reflector ve un cliente nuevo | Reutilizar `PathReconnectGate`; reautenticación rápida; QUIC/TLS solo en `DVRemoteLink` |
| Pantalla bloqueada | TX solo a través de Push to Talk del sistema | Implementar `PTChannelManager` cuando exista cuenta de pago |
| Botón de acción, Siri | Atajos (App Intents) para iniciar TX | Fase iOS-3 |
| Bluetooth | Botones de PTT como característica CoreBluetooth o reproducir/pausa | Puerto `DVPTTInput` |
| Instalación | Equipo gratuito: perfiles de 7 días, 3 dispositivos, sin push | Desarrollo y pruebas; uso diario requiere cuenta de pago |
| App Store | Conflicto GPL según la FSF; riesgo de patentes | No previsto |

## 7. MMDVM directo (investigación)
- Objetivo: usar un módem MMDVM o hotspot por USB como RF local, sin Pi-Star.
- MMDVMHost (GPL-2.0) documenta el lado host (`Modem.cpp`, `ModemPort.cpp`); se estudiaría el protocolo serie y se implementaría desde cero.
- Solo macOS (USB serie). Riesgos: estabilidad, tiempos, licencias por archivo. No compromete la versión estable.

## 8. Persistencia y sincronización
- Local: SQLite del sistema (actividad, last heard), Codable (perfiles, memorias), llavero (credenciales; atributo `AfterFirstUnlockThisDeviceOnly`).
- Sincronización entre dispositivos Apple (opcional, posterior): exportación/importación de perfiles sin credenciales; iCloud solo si hay cuenta de pago; nunca sincronizar contraseñas fuera del llavero.

## 9. Riesgos técnicos
| Riesgo | Mitigación |
|---|---|
| iOS suspende la app y cae el UDP | Relé de aviso propio o RX solo en primer plano; no prometer RX permanente |
| Un solo canal PTT del sistema frente a monitorización multiprotocolo | El canal PTT representa la «conversación activa»; `setChannelDescriptor` al cambiar de TG |
| Latencia y saltos en celular | Jitter buffer adaptativo medido en campaña antes de cambiar valores |
| Coste de CPU del vocoder en iPhone | Medido en M5 (~0,03 ms por trama AMBE+2); repetir en dispositivo real |
| Divergencia de código macOS/iOS | Puertos con pruebas compartidas; vistas separadas sobre el mismo estado |

## 10. Criterios de aceptación de la arquitectura
1. Los núcleos C y los módulos Swift compartidos compilan para `arm64-apple-macosx` y `arm64-apple-ios` (simulador) sin `#if os` fuera de los puertos.
2. Cada puerto tiene una implementación de prueba que permite ejecutar XCTest sin hardware de audio.
3. El modo autónomo funciona sin ningún servidor; el modo remoto y el relé de aviso son opcionales y desactivados por defecto.
4. El proveedor de vocoder activo se ve en la interfaz y queda en Gateway Activity.
5. Ningún protocolo nuevo modifica los núcleos existentes salvo por un cambio con pruebas de regresión.

## Referencias
- Apple, Push to Talk: https://developer.apple.com/documentation/pushtotalk y «Creating a Push to Talk app»: https://developer.apple.com/documentation/pushtotalk/creating-a-push-to-talk-app
- Apple Developer Forums, equipos personales sin Push Notifications: https://developer.apple.com/forums/thread/811929
- Apple, comparación de membresías (límites del equipo gratuito): https://developer.apple.com/support/compare-memberships/
- DroidStar, `iosaudiosession.mm` y `vocoder_plugin.h`: https://github.com/nostar/DroidStar
- MMDVMHost: https://github.com/g4klx/MMDVMHost
- AllStarLink ASL3: https://github.com/AllStarLink/ASL3
