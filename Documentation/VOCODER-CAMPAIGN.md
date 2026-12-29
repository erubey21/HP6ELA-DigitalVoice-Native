# Campaña consolidada de vocoders (diseño y herramienta)

Una sola orden ejecuta todas las comprobaciones y produce un único informe. Solo de laboratorio: no usa red ni el VPS.

```sh
Scripts/prepare-deps.sh --with-mbelib
python3 -m venv Lab/.venv && Lab/.venv/bin/pip install numpy      # solo laboratorio
PYTHON=Lab/.venv/bin/python3 Lab/vocoders/run_vocoder_campaign.sh \
    Lab/voices/sintesis.wav Lab/voices/humana.wav   (copias locales de ~/Downloads/hp6ela-voz, no distribuidas)
```

Para los cruces con blip25 hace falta `cargo` (Rust). Sin él, esas filas se marcan «no_ejecutado» y el resto se ejecuta.

## Entradas
- Admite WAVE_FORMAT_EXTENSIBLE (subformato PCM).
- No normaliza ni recorta.
- Si la frecuencia no es 8 kHz mono, convierte con `afconvert -d LEI16@8000 -c 1`, que viene en macOS, y lo registra en la fila `entrada`.
- Guarda el WAV original y cada recuperado en `wav/` para escucharlos.

## Pruebas por voz

| Prueba | Qué demuestra | Independencia |
|---|---|---|
| `neo_ida_vuelta` D-STAR, AMBE+2 e IMBE con BER 0, 1, 3 y 5 % | codificador → FEC → decodificador; bits de parámetros erróneos tras FEC; nivel, recortes, envolvente, retardo | Ninguna (propia) |
| `codec2` 3200/1600 | vocoder M17 | Codec 2 es la referencia |
| `dstar_fec_mmdvmhost` con 0, 1 y 2 bits volteados | los 9 bytes DV (Golay, entrelazado y aleatorizador) coinciden con MMDVMHost | Independiente (formato, no vocoder) |
| `cruce_*` (orden 0) | mbelib-neo ↔ blip25 en AMBE+2 e IMBE, en ambos sentidos | **Independiente** |
| `cruce_*` (orden 1) | control negativo: debe fracasar | — |
| `referencia_blip25_*` | calidad de blip25 consigo mismo, para comparar | — |
| `fec_codigo_frente_blip25` | Golay, Hamming y PN de 72 y 144 bits idénticos | **Independiente** |
| `produccion_ida_vuelta` (0.3.0) | lo mismo que `neo_ida_vuelta` pero a través del **motor de producción** (`dv_vocoder`: limitador, contextos) | Ninguna (propia) |
| `produccion_dstar_dv_mmdvmhost` (0.3.0) | los 9 bytes DV que genera el motor de producción son válidos para MMDVMHost | Independiente (formato) |
| `produccion_fec_frente_blip25` (0.3.0) | la trama FEC del motor de producción es idéntica bit a bit a los vectores de código de blip25 para los mismos parámetros | **Independiente** |
| `cruce_*_blip25_fec_a_produccion` (0.3.0) | blip25 codifica voz y FEC; el decodificador de producción la reproduce | **Independiente** |

Herramienta: `Lab/vocoders/dvv_x.c`, compilada con `Sources/CDVCodec/dv_vocoder.c`: lo que se mide es el código que
lleva la app. El veredicto también exige `identica: true` en `produccion_fec_frente_blip25` y 0 errores en las filas
DV sin bits volteados.

La pérdida de tramas y la saturación de entrada se miden con BER y con la entrada sin normalizar. La pérdida de paquetes IP se prueba en el laboratorio de protocolos, no aquí, porque el BER de RF no equivale a pérdida de datagramas.

## Métricas (`acoustic.py`)
- Alineación por correlación cruzada (0–100 ms).
- Nivel en dB sobre tramas activas (a menos de 35 dB del máximo).
- Distancia log-espectral (LSD) de 300 a 3400 Hz.
- Correlación de envolvente.
- Pico y muestras recortadas.

No son PESQ ni POLQA, y la correlación de envolvente **no es un porcentaje de inteligibilidad**.

La LSD de esta herramienta (ventana de 256, por bin) no es comparable con la de mbelib-neo (4,5–4,9 dB). Solo sirve para comparar rutas entre sí.

## Pendiente en el diseño
- La frecuencia fundamental y el silencio estabilizado se medirán en la fase C:
  - estimador de F0 por autocorrelación sobre tramas sonoras;
  - nivel residual de las tramas de silencio de la entrada.
- Contraste independiente del vocoder D-STAR (ROADMAP, fase C): sigue pendiente. Vía autorizada: Analog_Bridge en un entorno aislado, solo si es estrictamente necesario y con autorización previa. Mientras tanto D-STAR no se declara interoperable.
