# HP6ELA Digital Voice Native

**Aplicación nativa multimodo de voz digital para macOS, desarrollada para la comunidad de radioaficionados.**

[English](README.md) · Candidata a beta pública **0.9.0-rc5** (pre-lanzamiento) · macOS 14 o posterior en Apple Silicon · GPL-3.0-or-later

HP6ELA Digital Voice Native permite a un radioaficionado con licencia escuchar y hablar en reflectores de voz digital directamente desde un Mac, con su micrófono y sus altavoces. Los protocolos y los vocoders funcionan dentro de la aplicación. No hace falta hotspot, servidor DVSwitch o MMDVM_Bridge, VPS, Docker, Rosetta ni dispositivo AMBE.

> **Software en beta.** El proyecto necesita operadores de todo el mundo que lo prueben en sus Mac y en sus redes, y que informen de lo que funciona y de lo que falla. Véase [Cómo colaborar](CONTRIBUTING.md).

## Modos

| Modo | Protocolo de red | Vocoder | Pruebas reales del autor (Panamá) |
|---|---|---|---|
| **M17** | Reflectores mrefd (M17, URF, VEX) | Codec 2 3200/1600 | RX/TX en reflectores públicos |
| **DMR** | Homebrew/MMDVM (ADN Systems, BrandMeister, FreeDMR y masters similares) | AMBE+2 (software) | QSO en ADN Systems |
| **YSF DN / VW** | Reflectores YSF y pYSFReflector3, DG-ID | AMBE+2 / IMBE | RX/TX (DN) |
| **FCS** | Salas FCS (xreflector.net) | AMBE+2 / IMBE | RX/TX |
| **D-STAR** | DExtra (XRF), DPlus (REF, con registro), DCS; XLX con los tres | AMBE 2400 (software) | RX/TX y eco en REF035, XRF499 y DCS499 |
| **NXDN** | NXDNReflector | AMBE+2 | RX/TX |
| **P25** | P25Reflector | IMBE | RX/TX con Parrot |
| **AllStarLink** | IAX2 (registro ASL3 o IAX directo) | μ-law | RX/TX con Parrot 2002/55553 |

Las «pruebas reales del autor» son las que hizo el propio autor. Otras redes, otros Mac y otras versiones de macOS **no** están verificados todavía. Sus informes son los que harán avanzar cada línea (véase la [hoja de ruta](ROADMAP.md)).

De la sesión D-STAR del 28 de diciembre de 2026 quedan dos casos abiertos: DCS001 Z enlazó pero no devolvió eco, y XRF070 E no enlazó. Ninguno es un defecto confirmado de la aplicación, porque no se comprobó el lado del reflector.

## Diferencias con los sistemas basados en servidores

Muchas configuraciones para Mac y PC envían el audio a un servidor DVSwitch o MMDVM_Bridge, o a un hotspot que ejecuta el protocolo y el vocoder AMBE. Esta aplicación hace ese trabajo en el propio Mac:

- **Menos piezas.** No hay un servidor intermedio que mantener ni un segundo juego de credenciales en un VPS.
- **Una contrapartida.** La voz AMBE y AMBE+2 se codifica y decodifica por software (mbelib-neo), no con un chip DVSI. Véase *Patentes y vocoders* más abajo.
- **Lo que no hace.** No hace puentes entre protocolos. Nunca se conecta ni transmite sola: usted decide cuándo enlazar y cuándo pulsar el PTT.

## Primeros pasos

1. Consulte los archivos disponibles y sus sumas SHA-256 en la página de la versión (véase [INSTALL](INSTALL.md)). Si no hay instalador disponible, consulte [BUILD](BUILD.md) para compilar desde el código fuente.
2. En el primer arranque, indique su indicativo. La app también le pide el DMR ID (para DMR y P25) y el NXDN ID (para NXDN) si usa esos modos. La TX queda bloqueada mientras falten los datos que necesita cada modo.
3. Las contraseñas de cada red (un master DMR, AllStarLink) se escriben en el panel de esa red y se guardan en el llavero de macOS.
4. Elija un modo y un reflector del directorio o de los favoritos, conéctese y pulse el PTT con el botón o la barra espaciadora.
   - «Solo recepción» bloquea cualquier transmisión.
   - Un TOT configurable limita cada transmisión.

La app incluye como favoritos editables los destinos públicos de **Chiriquí-Link** (Panamá), junto con los directorios internacionales. Puede añadir los suyos.

## Privacidad

La app no tiene telemetría, cuentas ni analíticas. Los ajustes, el historial y las cachés quedan en su Mac, y las contraseñas van al llavero de macOS. Véase [PRIVACY](PRIVACY.md).

## Patentes y vocoders

La implementación por software de AMBE+2 (DMR, NXDN, YSF DN, FCS) podría estar comprendida en una patente estadounidense de Digital Voice Systems, Inc. Según Google Patents vence hacia el 20 de mayo de 2028; esa estimación no es una conclusión jurídica. Esta app usa una implementación por software (mbelib-neo) sin licencia de DVSI.

Una licencia de derechos de autor no es una autorización de patentes. No se concluye que el uso o la distribución de esta implementación sea lícito en una jurisdicción determinada. El proyecto no afirma que ningún vocoder esté libre de patentes. Hay más detalles en [THIRD-PARTY-NOTICES](THIRD-PARTY-NOTICES.md) y en `Documentation/LICENSING-AND-PATENTS.md`.

## Apoyar el proyecto

HP6ELA Digital Voice Native es gratuita: sin suscripciones, sin publicidad y sin funciones de pago.

**Support the development of HP6ELA Digital Voice Native.** Su aportación voluntaria ayuda a financiar el desarrollo, las pruebas, los equipos y la distribución.

[Donar con PayPal](https://www.paypal.com/donate/?business=77EZUFTVSVHPN&no_recurring=0&item_name=Support+HP6ELA+Digital+Voice+Native%2C+a+free%2C+open-source+macOS+application+for+the+worldwide+amateur+radio+community.&currency_code=USD)

Las donaciones no desbloquean nada en la app. Los informes de errores y de pruebas valen igual.

## Agradecimientos

Un agradecimiento especial a **HP3ICC**, por su orientación y colaboración técnica, como responsable técnico de Chiriquí-Link, Sysop de ADN Systems Panamá 7141 y uno de los Sysops de ADN Systems Global; y a **HP3BSM**, propietario e impulsor de Chiriquí-Link Panamá. Asimismo, a las comunidades y proyectos de código abierto que hicieron posibles las tecnologías utilizadas. Estos agradecimientos no atribuyen la autoría de la aplicación ni implican respaldo institucional.

## Proyecto

- Autor y creador: **Erubey L. Agudo Arenas, HP6ELA** (Panamá) — erubey21@hotmail.com
- Licencia: [GPL-3.0-or-later](LICENSE). Los componentes de terceros conservan sus licencias: [THIRD-PARTY-NOTICES](THIRD-PARTY-NOTICES.md).
- [Matriz de compatibilidad RX/TX](Documentation/MATRIX-RX-TX.md) · [Cambios](CHANGELOG.md) · [Hoja de ruta](ROADMAP.md) · [Seguridad](SECURITY.md) · [Cómo colaborar](CONTRIBUTING.md)

Es un proyecto independiente de radioaficionado. No está afiliado ni cuenta con el respaldo o el patrocinio de Apple, Digital Voice Systems, Inc. (DVSI), DVSwitch, ADN Systems, BrandMeister, AllStarLink, Inc., el M17 Project, Pi-Star, DVRef ni ninguna otra organización mencionada. Las marcas pertenecen a sus titulares.

73 de HP6ELA.
