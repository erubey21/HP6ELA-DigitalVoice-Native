# Criterios de aceptación medibles

Las cifras de rendimiento se fijan como **objetivos de ingeniería** que se medirán en el MacBook Pro M5.

La referencia actual es la VM Linux x86_64 de 2 vCPU donde se hizo la fase A:

- ida y vuelta completa de mbelib-neo: 0,041–0,049 ms por trama de 20 ms;
- Codec 2 3200: RTF 0,0035.

Cifras ya medidas en el M5 (Native 0.5.2 Release, 2026-12-10): AMBE 2400 0,042/0,011 ms, AMBE+2 0,028/0,007 ms e IMBE 0,021/0,006 ms por trama (codificación/decodificación); memoria residente máxima 194 MB. Detalle en TEST-RESULTS.md.

## Generales (todas las versiones)

| # | Criterio | Medición |
|---|---|---|
| G1 | Mach-O solo arm64; sin Rosetta | `lipo -archs` = `arm64` (Scripts/audit-arm64.sh) |
| G2 | Sin Homebrew, Qt, Electron, contenedor ni VM obligatorios | `otool -L` solo `/usr/lib`, `/System/Library`, `@rpath`, `@executable_path` |
| G3 | Sin regresiones de HP6ELA Digital Voice Remote 0.4.0 (otra aplicación) | sus 62 XCTest siguen pasando en su árbol sin cambios; funciones de Remote 0.4.0 disponibles por el backend remoto |
| G4 | Pruebas propias | `Scripts/test.sh` sin fallos; C con ASan y UBSan sin informes |
| G5 | Interfaz sin bloqueos | ninguna operación de red o audio en el hilo principal; hilo principal < 16 ms por actualización, medido con Instruments en la fase B |
| G6 | Credenciales | ninguna contraseña en UserDefaults, registros ni informes; prueba automatizada de búsqueda de secretos en los registros |

## Rendimiento (objetivos para medir en el M5)

| # | Criterio | Objetivo |
|---|---|---|
| R1 | Codificación más decodificación por trama de 20 ms, por vocoder | ≤ 2 ms (10 % del intervalo) en el percentil 99. Medición: `test_dv_vocoder` (registro de pruebas), `SMOKE-VOCODER` (prueba de arranque) y Ajustes → Diagnóstico. Referencia Linux x86_64 (2 vCPU) con el motor de producción: cod. 0,033–0,040 ms, dec. 0,014–0,015 ms de media; máximos ≤ 0,5 ms |
| R2 | Latencia boca-a-red en TX M17 | ≤ 80 ms: 40 ms de trama más cola, sin contar la red |
| R3 | Latencia red-a-altavoz en RX M17 | ≤ 160 ms: jitter de 3 tramas más el búfer de salida |
| R4 | CPU con seis redes enlazadas y un flujo RX | ≤ 5 % de un núcleo de rendimiento de media en 10 min |
| R5 | Memoria | sin crecimiento sostenido: pendiente < 1 MB/h en una prueba de 8 h |
| R6 | Arranque hasta la ventana | ≤ 2 s |
| R7 | Reconexión tras perder el enlace | primer reintento ≤ 2 s; backoff ≤ 60 s |

## Por protocolo (para declararlo autónomo funcional)
1. Biblioteca ARM64 compilada (G1).
2. Vocoder RX validado. Los criterios cambian según el vocoder.
   - **Codec 2 (M17).** El PCM que entrega la aplicación es idéntico, muestra a muestra, al que produce la implementación de referencia (`c2dec` 1.2.0) con las mismas cargas útiles. Además: 0 recortes añadidos por la aplicación y escucha sin artefactos ajenos al códec.
     - Su nivel no se usa como criterio porque depende del códec y del fragmento: en la fase A se midió de −0,1 a +1,8 dB.
   - **mbelib-neo (AMBE 2400, AMBE+2 e IMBE)**, con voces reales en canal limpio:
     - nivel de salida respecto a la entrada dentro de ±1,5 dB;
     - 0 muestras recortadas;
     - correlación de envolvente ≥ 0,90;
     - escucha sin artefactos anotados.
3. Vocoder TX validado. Los mismos criterios, más un cruce con un decodificador independiente, cuando exista uno, cuyo nivel quede a ±1 dB de su propia ida y vuelta.
4. Tramas contrastadas con una implementación independiente: 100 % de tramas idénticas o aceptadas.
5. Conexión autenticada (DMR): desafío-respuesta aceptado por un servidor de laboratorio y por la red real.
6. RX de laboratorio:
   - 0 pérdidas sin degradación inyectada;
   - con 5 % de pérdida, reordenación y duplicados inyectados, el audio continúa y se registran pérdidas, duplicados y tardías.
7. TX de laboratorio: recibida por un cliente o reflector independiente con 0 pérdidas.
8. Fin de transmisión correcto: el terminador lo reconoce el oráculo, también con TOT, pérdida de enlace y suspensión.
9. RX en red real autorizada: 30 min sin desconexión no explicada.
10. TX en red real autorizada: eco o QSO coordinado confirmado por otro operador.
11. Sin regresiones en otros modos (G3, G4).
12. Licencias documentadas (LEGAL-DEPENDENCIES.md actualizado).

Justificación de los umbrales acústicos:

- **±1,5 dB (mbelib-neo).** Es el umbral a partir del cual la prueba de integración del Secure TX Gateway 1.0.0 propone una corrección de nivel. mbelib-neo declara ≤ 0,2 dB frente a DVSI; en la fase A, sobre voz real, se midieron entre −1,22 y +0,52 dB en canal limpio (cuatro voces públicas de Codec 2).
- **Envolvente ≥ 0,90.** En la fase A, todas las rutas sanas dieron entre 0,933 y 0,986. Los controles negativos (orden de bits erróneo) dieron ≤ 0,603. El umbral separa ambos grupos.

Desde 0.2.0, la **alineación** de la medida es por envolvente, no por forma de onda. Es un cambio del método de medida, no de los umbrales: se justifica en ANALISIS-CAMPANA-M5.md con los WAV del M5. Los veredictos se calculan con `Lab/vocoders/veredicto.py`.

Cambiar cualquiera de estos umbrales exige una nota en CHANGELOG con el motivo, nunca para pasar una prueba.

## Fase E — laboratorio de protocolos (Lab/protocols/veredicto_protocolos.py)
- **Contraste bit a bit** contra MMDVMHost, YSF2DMR y NXDNGateway:
  - 0 fallos y más de 0 comparaciones;
  - DG-ID 00–99 incluido.
- **Control negativo:** con un bit alterado, el contraste **debe fallar**.
- **TX sin habilitar:** el núcleo devuelve −2, no envía ningún paquete y no hay eco.
- **Eco del Parrot oficial** (YSFParrot / NXDNParrot) con voz humana y sintética:
  - audio idéntico bit a bit a la referencia local;
  - número de tramas esperado;
  - 0 pérdidas, 0 tramas ocultadas;
  - cierre con terminador.
  - La acústica es informativa, con los umbrales de la campaña.
- **Degradación** (endurecida en 0.6.2):
  - con pérdidas del 5 %: pérdidas > 0, ocultación > 0 y tramas + ocultadas = tramas enviadas (con relleno);
  - con duplicados del 5 %: duplicados > 0, sin pérdidas ni ocultación y tramas = enviadas (con relleno);
  - reordenamiento: informativo.
- **Reconexión** tras detener el reflector: 2 o más enlaces, 1 o más pérdidas, estado final LINKED y 0 datos enviados.
- **Validez de cada ejecución (0.6.2).** Si no se cumple, la prueba falla con el motivo; se repite, no se tolera.
  - El cliente termina con código 0.
  - El equipo no entra en reposo durante la prueba (en macOS, `kern.waketime` sin cambios).
  - La duración queda dentro de su límite: eco y degradación, 2 × duración de la voz + 20 s; TX bloqueada, 20 s; reconexión, 35 s.
  - El puerto UDP del Parrot está libre antes de arrancarlo.
  - Una señal recibida por el laboratorio es un fallo, con la lista de procesos.
- **pYSFReflector3:**
  - se usa la copia local verificada del commit fijado;
  - todas las pruebas presentes, y todos los clientes terminan solos con su resumen;
  - si queda «omitido», cuenta como no superado.
- **Aceptación de la fase F:** 3 campañas de laboratorio consecutivas superadas (protocolos y pYSF) en el M5 (`HP6ELA_LAB_RUNS`, por omisión 3), con el equipo despierto (`caffeinate`).
- **Declaración del protocolo:** no se declara interoperable sin RX y TX reales coordinadas con un tercero (HP3ICC).
