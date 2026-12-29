/* Laboratorio: ida y vuelta Codec 2 (modo 3200 o 1600) de PCM 8 kHz s16. uso: c2rt 3200|1600 < in > out */
#include <codec2/codec2.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(int argc, char** argv) {
    int m = argc > 1 ? atoi(argv[1]) : 3200;
    struct CODEC2* c = codec2_create(m == 1600 ? CODEC2_MODE_1600 : CODEC2_MODE_3200);
    int n = codec2_samples_per_frame(c); short in[320], out[320]; unsigned char b[16]; long f = 0;
    for (;;) { size_t r = fread(in, 2, (size_t)n, stdin); if (!r) break; if ((int)r < n) memset(in + r, 0, (size_t)(n - (int)r) * 2);
               codec2_encode(c, b, in); codec2_decode(c, out, b); fwrite(out, 2, (size_t)n, stdout); f++; }
    fprintf(stderr, "codec2 %d tramas=%ld bytes/trama=%d\n", m, f, codec2_bytes_per_frame(c));
    codec2_destroy(c); return 0;
}
