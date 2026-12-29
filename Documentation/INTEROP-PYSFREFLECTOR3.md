# Interoperabilidad con pYSFReflector3 (HP3ICC) — native-0.6.0

Revisión del reflector YSF multisala de HP3ICC, usado **solo como referencia del lado del servidor**. La app no lo
incluye, no lo necesita y no depende de Docker ni de ningún reflector.

## Fuente revisada

| Elemento | Valor |
|---|---|
| Enlace indicado por el operador | `https://gitlab.com/hp3icc/pYSFReflector3` |
| Acceso a GitLab | **No fue posible.** El proxy de esta sesión bloquea `gitlab.com` para git, y GitLab no permite leer los archivos con la herramienta web (robots). Solo se pudo ver la portada: GPL-3.0-or-later, 41 commits, rama `main`, creado el 12-01-2025. |
| Copia revisada | `https://github.com/hp3icc/pYSFReflector3`, commit `dab2d6f5916cda08396901bc1af65576f58e6219` (2026-12-13, «Log the gateway address (IP:port) of each stream»), mismo autor (Esteban Mackay Q., HP3ICC). |
| Proyecto original | IU5JAE `pYSFReflector3`, `8a9dbd75` (2026-04-15). |
| Diferencias con el original | Solo `YSFReflector` (registro de la dirección IP:puerto de la pasarela; ajustes de `datetime`) y el panel PHP. Protocolo, DG-ID y salas: sin cambios. |

**Hipótesis no verificada:** que el repositorio de GitLab tenga el mismo contenido que el de GitHub. Coinciden el autor, el
nombre, la licencia y el número de commits del historial común, pero no se pudo comparar archivo por archivo.

## Hallazgos verificados en el código (YSFReflector, `RunServer`)

| Tema | Comportamiento | Efecto en nuestro cliente |
|---|---|---|
| Sondeo | `YSFP` + indicativo (14 B). Responde `YSFPREFLECTOR ` (14 B). Da de baja a la estación tras 60 s sin sondeo. | Compatible: sondeamos cada 5 s; el nombre mostrado es «REFLECTOR». |
| Desconexión | `YSFU` desde la misma IP:puerto. | Compatible (enviamos 3). |
| Datos | Solo `YSFD` de **155 bytes** exactos; identifica a la estación por IP:puerto, no por el indicativo. Sustituye por espacios los bytes no imprimibles de los campos de texto. | Compatible: siempre 155 B y campos ASCII. |
| Sala (DG-ID) | La sala de cada estación es: puerto auxiliar, sufijo `-nn` en el indicativo de pasarela, «volver a casa» (`home.db`), la última sala guardada por indicativo (`dgid.json`) o la sala por omisión. | Sin TX, entramos en la sala guardada o en la de omisión. |
| Cambio de sala | Solo en una **cabecera** (FI=0) cuyo DG-ID del FICH (campo SQ) esté en la lista y sea distinto del actual. Esa transmisión **solo cambia de sala y no se retransmite**. DG-ID 00: no cambia de sala. DG-ID fuera de la lista: se registra como no válido y se usa la sala actual. SQ=127: no abre la llamada. | Nuestro FICH lleva el DG-ID de TX en SQ (como MMDVMHost). La app avisa en el registro de que la primera TX con un DG-ID nuevo solo cambia de sala. |
| Sala local | Las llamadas en el DG-ID `local` nunca salen a otras estaciones. | Comprobado en el laboratorio. |
| Opciones `YSFO` | `YSFO` + indicativo(10) + opciones(36) (50 B, formato de YSFGateway `Options=`). El texto antes de `;` se toma como sala inicial si está en la lista. | **Añadido (opcional):** «Sala al conectar». Solo señalización; nunca transmite voz. Los demás reflectores lo ignoran. |
| Retransmisión | A las estaciones de la misma sala, excepto al emisor. El FICH y la cabecera de red de 35 B (incluido el origen, bytes 14–23) **no se modifican**. Con `prefix=1` reescribe el origen del CSD1 de la cabecera como `nn/INDICATIVO` y, **solo en VD modo 2**, el DCH de FN=1. Las tramas VW (DT=3) y VD modo 1 pasan intactas. | Mostramos el origen del paquete de red: sin prefijo. Audio idéntico (comprobado DN y VW). |
| DN / VW | No transcodifica. Bloquea al inicio solo los datos FR (DT=1 con FT 1 o 2). | DN y VW pasan. |
| Tiempo máximo de TX | `Timeout` (190 s en el ejemplo, 240 s por omisión) corta la llamada y bloquea el indicativo `Treactivate` segundos (900 s en el ejemplo, 1800 s por omisión). | Nuestro TOT por omisión es 180 s. Ajustes avisa si se sube por encima de 180 s. |
| PTT repetido (Wild-PTT) | La función existe, pero está desactivada en este código (`return` al inicio). | Sin efecto. |
| Estado / versión | `YSFS` (ID, nombre, descripción, número de estaciones); `YSFV`; `YSFI` solo se registra. | No los usamos. |

## Pruebas añadidas

- **C** (`test_ysf`, ASan/UBSan, 20 comprobaciones nuevas):
  - cabecera y DCH reescritos como lo hace pYSF, en DN y VW: el audio es idéntico, el origen no lleva prefijo, se conservan el DG-ID 31 y el modo;
  - formato del `YSFO` igual al de YSFGateway e interpretado como lo hace pYSF;
  - el `YSFO` sale tras cada sondeo y al enlazar, nunca sin configurarlo y nunca habilita la TX;
  - la respuesta `YSFPREFLECTOR ` enlaza.
- **XCTest** (`PYSFReflectorCompatTests`, 3): validación de la sala al conectar, el `YSFO` llega al reflector y nunca envía voz, y por omisión no se envía.
- **Laboratorio** `Lab/pysf/run_pysf_lab.sh`: el reflector real, fijado en `dab2d6f5`, como servidor aislado en 127.0.0.1, con el núcleo de producción. Resultado en Linux el 2026-12-15: **RESULTADO GLOBAL: OK**.
  - DN y VW en la misma sala: retransmitidos e idénticos a la referencia local, con el origen correcto.
  - Una estación en otra sala (50) no recibe nada.
  - La sala 9 asignada por `YSFO` recibe la segunda TX con DG-ID 09. La primera solo cambió de sala, y el registro del servidor lo confirma.
  - Las llamadas en el DG-ID local no se retransmiten.
  - `Scripts/validate.sh` lo ejecuta en la campaña. Si no se pueden obtener el reflector o sus dependencias de Python, queda **OMITIDO** y no cuenta como fallo.

## No verificado

- El comportamiento de PA-Chiriqui-Link (24542) u otros reflectores públicos de HP3ICC (versión instalada, lista de salas,
  `prefix`, tiempos). Las pruebas reales las inicia el operador; la primera, solo en recepción.
- Puertos auxiliares, alias de reflector y «volver a casa»: son configuración del servidor y no requieren nada del cliente.
