# Licencias y patentes

Fecha: 2026-12-11. Versión de referencia: native-0.5.2.

> No soy abogado. Este documento ordena hechos verificables y riesgos abiertos para que el operador decida. No afirma la legalidad de nada en Panamá ni en otro país, ni la ausencia de patentes. El inventario detallado de dependencias sigue en LEGAL-DEPENDENCIES.md; aquí se fija la estrategia.

## 1. Distinciones que rigen todo el documento
1. **Licencia de código ≠ licencia de patente.** La GPL concede permisos de copyright sobre el código. No concede licencias de patentes de terceros (DVSI no es parte de ninguna licencia GPL). mbelib-neo lo dice expresamente en su aviso de patentes.
2. **Uso ≠ distribución.** Las obligaciones de la GPL nacen al distribuir. El riesgo de patentes no depende de distribuir: también puede alcanzar al uso, según la jurisdicción.
3. **Las patentes son territoriales.** Una patente de EE. UU. rige en EE. UU. La existencia de equivalentes en Panamá **no se ha evaluado**.
4. **Que una patente expire no es una autorización**; solo elimina ese obstáculo concreto.
5. **Marcas.** AMBE es marca registrada y AMBE+2 e IMBE son marcas de DVSI; NXDN es de Icom y JVC KENWOOD; System Fusion y Wires-X, de Yaesu. Solo se usan para indicar interoperabilidad.

## 2. Licencia del proyecto
- **GPL-3.0-or-later** (adoptada el 2026-12-08), condicionada a la auditoría de dependencias.
- Compatible con mbelib-neo (GPL-2.0-or-later), Codec 2 (LGPL-2.1), pffft-neo (GPL-2.0-or-later) y código GPL-3.0-or-later (DroidStar por archivo, mrefd, dsd-neo).
- **Incompatible** con archivos **GPL-2.0-only** (por ejemplo `MMDVMHost/YSFPayload.cpp`, DUDE-Shield): solo se usan como oráculo de laboratorio.
- No se incorpora código sin licencia declarada (DroidStar `imbe_vocoder/`, OP25 `imbe_vocoder`, `md380_vocoder`) ni AGPL-3.0-only (pyM17).
- El enlace dinámico no se usa como argumento para evitar la GPL.

## 3. Situación de patentes por vocoder

| Vocoder | Protocolos | Patente relevante conocida | Estado según la fuente | Calidad de la fuente |
|---|---|---|---|---|
| **AMBE+2 3600x2450** (half-rate) | DMR, NXDN, YSF DN, P25 fase 2, dPMR | **US 8,359,197 B2**, «Half-rate vocoder», Digital Voice Systems Inc.; prioridad y presentación 2003-04-01; concedida 2013-01-22 | Google Patents: «Active», **vencimiento ajustado 2028-05-20** (el estado es una suposición de Google, no una conclusión jurídica) | Primaria (Google Patents) |
| ídem | ídem | Familia europea **EP1465158B1, EP1748425B1** | Según una fuente secundaria, vencidas a los 20 años, a más tardar el 2024-03-26; solicitudes de DVSI pendientes podrían concederse | Secundaria; **pendiente de verificar en el Registro Europeo de Patentes** |
| **AMBE 3600x2400** | D-STAR | Patentes de la familia AMBE original | Según una fuente secundaria, fuera de patente desde diciembre de 2017 | Secundaria |
| **IMBE 7200x4400** | P25 fase 1, YSF VW | Patentes MBE/IMBE originales | Según fuentes secundarias, vencidas; una lista de patentes DVSI vencidas incluye US 5,226,084, 6,199,037, 6,377,916, 6,912,495, 7,634,399, 7,970,606, 8,315,860 y 8,595,002 | Secundaria; verificar cada número en el registro oficial |
| **Codec 2** 3200/1600 | M17 | No evaluadas | Proyecto LGPL-2.1 concebido como alternativa abierta | — |
| μ-law (G.711) y otros de Asterisk | AllStarLink (IAX2) | No evaluadas | — | Evaluar antes de la fase G |

mbelib-neo declara que no ha obtenido autorización de patentes de terceros, que no invoca el uso educativo o de investigación como excepción y que mantiene AMBE+2 activado con una revisión de patentes fechada en su repositorio.

## 4. Opciones para AMBE+2 hasta 2028

| Opción | Riesgo de patente (EE. UU.) | Coste | Autonomía | Plataformas |
|---|---|---|---|---|
| A. Vocoder software local (mbelib-neo), uso personal | Riesgo abierto, documentado (decisión del operador del 2026-12-08) | Nulo | Total | macOS, iOS |
| B. Hardware DVSI (AMBE-3000 USB: ThumbDV, DVstick 30) | El chip se vende con su licencia | Compra del dispositivo | Total | macOS (USB serie); iOS no |
| C. Vocoder remoto propio (DVSwitch del operador) | Se traslada al servidor del operador; mismo fondo si el servidor usa software | Servidor existente | Depende del servidor | macOS, iOS |
| D. No ofrecer AMBE+2 en binarios públicos hasta el vencimiento | Mínimo para la distribución | Pérdida de DMR/NXDN/YSF DN en esos binarios | — | — |

Recomendación de planificación (decide el operador):
- Uso personal: mantener **A**, con **B** y **C** disponibles por la interfaz modular de vocoders.
- Distribución pública de binarios antes de 2028-05-20: **D** o **B** por defecto, y **A** solo como compilación del propio usuario a partir del código fuente, con aviso claro.
- Revisar esta tabla al verificar las familias europeas y antes de cualquier publicación.

## 5. Distribución y tiendas
- **App Store (iOS y macOS):** la FSF considera que los términos de la App Store imponen restricciones adicionales incompatibles con la GPL; Apple retiró VLC (2011) y GNU Go tras reclamaciones de titulares de copyright. Con código GPL de terceros (mbelib-neo) el proyecto no puede reetiquetar la licencia. **No previsto.**
- **DMG propio:** viable con oferta de la fuente correspondiente completa (código propio, scripts, commits de Codec 2 y mbelib-neo). Notarización solo con cuenta de desarrollador.
- **iOS personal:** compilación del propio usuario con Xcode. Con equipo gratuito: perfiles de 7 días y sin Push Notifications; Push to Talk en segundo plano requiere el programa de pago.

## 6. Datos de terceros
| Datos | Condiciones conocidas | Uso permitido en el proyecto |
|---|---|---|
| DVRef (hosts YSF, NXDN, P25, M17…) | CC BY 4.0, con atribución; API anónima limitada a 1 consulta por recurso cada 6 h | Descarga por la app; atribución visible en Ajustes → Fuentes |
| Pi-Star `*_Hosts.txt` | Generados desde DVRef | Igual |
| RadioID `user.csv`, `nxdn.csv` | Uso personal; prohibido reflejar, republicar o uso comercial | Descarga por cada usuario, máximo diaria; **nunca empaquetar la base** |
| M17 Project hostfiles | Datos DVRef, CC BY 4.0 | Igual que DVRef |
| HP3ICC (espejos) | Con permiso del operador del servicio | Fuente secundaria |

## 7. Pendientes antes de publicar código o binarios
1. Tablas TETRA de mbelib-neo con licencia sin resolver: hoy no entran en el binario (auditado en cada compilación), pero sí en la fuente que se ofrecería → resolver o excluir del árbol publicado.
2. Verificar en registros oficiales (USPTO, EPO) cada patente citada en §3 y buscar equivalentes en Panamá (DIGERPI).
3. Revisión de patentes de los códecs de AllStarLink antes de la fase G.
4. Decisión escrita del operador sobre la opción de §4 para binarios públicos.
5. THIRD-PARTY-NOTICES, LICENSES/ y SBOM generados y revisados en la misma compilación que se publica.

## 8. Criterios de aceptación
1. Cada binario lleva SBOM, avisos y SHA-256, y su fuente correspondiente es reconstruible desde commits fijados.
2. `audit-arm64.sh` confirma 0 símbolos TETRA y la ausencia de código sin licencia.
3. La interfaz muestra el proveedor de vocoder por flujo y permite desactivar el vocoder software por protocolo.
4. Ningún documento del proyecto afirma que un vocoder «es legal» o «está libre de patentes»; solo se citan hechos con su fuente.

## Referencias (consultadas el 2026-12-11)
- Google Patents, US 8,359,197 B2: https://patents.google.com/patent/US8359197B2/en
- mbelib-neo (licencia y aviso de patentes): https://github.com/arancormonk/mbelib-neo
- tcd-xombe-plugin (fuente secundaria sobre EP1465158/EP1748425): https://github.com/jcmerg/tcd-xombe-plugin
- mbevoc (fuente secundaria, lista de patentes DVSI vencidas): https://github.com/nnamon/mbevoc
- KB9MWR, «Improving Open-AMBE for D-Star» (fuente secundaria): https://www.qsl.net/kb9mwr/projects/dv/codec/ambe.html
- DVSI, AMBE+2: https://dvsinc.com/soft_products/ambe_p2.shtml
- VLC y la App Store: https://www.computerworld.com/article/1347653/gplv2-blocks-vlc-from-apple-s-app-store.html
- Unified Radios, créditos (DVRef CC BY 4.0): https://unifiedradios.com/credits
- Inventario detallado: LEGAL-DEPENDENCIES.md y SOURCES.md
